import Foundation

/// Fast local network sweep done natively by the app: one ICMP echo to every
/// address of the subnet (unprivileged ICMP datagram socket, which iOS allows),
/// then TCP connect probes for hosts that ignore ping, then reverse DNS.
/// Linux tools cannot do ARP or raw-socket scans on iOS, and spawning hundreds
/// of `ping` processes under the interpreter is slow, so this is the backend
/// for `pocketbox-lan-scan` and the Dashboard's network view.
nonisolated enum LANScanner {
    struct Host: Sendable, Identifiable, Hashable {
        let address: String
        var name: String?
        var foundBy: String
        var openPorts: [Int]
        var latencyMS: Double?
        var id: String { address }
    }

    static let discoveryPorts = [80, 443, 22, 445, 62078, 8080, 554, 7000]
    static let commonPorts = [21, 22, 23, 53, 80, 81, 139, 443, 445, 548, 554, 631, 1883, 3000, 3389, 5000, 5173, 5900,
                              7000, 8000, 8008, 8080, 8081, 8123, 8443, 8888, 9000, 9100, 32400, 62078]

    /// Addresses to scan (at most 1024; larger subnets are clipped to the /22 around `ip`).
    static func hosts(ip: String, prefix: Int) -> [String] {
        let parts = ip.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4 else { return [] }
        let value = parts[0] << 24 | parts[1] << 16 | parts[2] << 8 | parts[3]
        let bits = UInt32(max(22, min(prefix, 30)))
        let mask: UInt32 = bits == 0 ? 0 : ~UInt32(0) << (32 - bits)
        let network = value & mask
        let count = (~mask)
        guard count >= 2 else { return [] }
        return (1..<count).compactMap { offset -> String? in
            let host = network + offset
            guard host != value else { return nil }
            return "\(host >> 24).\(host >> 16 & 0xFF).\(host >> 8 & 0xFF).\(host & 0xFF)"
        }
    }

    @concurrent static func scan(ip: String, prefix: Int, probePorts: Bool, bonjour: [DeviceDiscovery.Device]) async -> [Host] {
        let targets = hosts(ip: ip, prefix: prefix)
        var found: [String: Host] = [:]

        for (address, latency) in pingSweep(targets) {
            found[address] = Host(address: address, name: nil, foundBy: "ping", openPorts: [], latencyMS: latency)
        }
        let silent = targets.filter { found[$0] == nil }
        for (address, port) in await connectSweep(silent, ports: discoveryPorts) where found[address] == nil {
            found[address] = Host(address: address, name: nil, foundBy: "tcp/\(port)", openPorts: [port], latencyMS: nil)
        }
        let inSubnet = Set(targets).union([ip])
        for device in bonjour {
            guard let address = device.addresses.first(where: { inSubnet.contains($0) }) else { continue }
            var host = found[address] ?? Host(address: address, name: nil, foundBy: "bonjour", openPorts: [], latencyMS: nil)
            host.name = host.name ?? device.name
            if device.port > 0, !host.openPorts.contains(device.port) { host.openPorts.append(device.port) }
            found[address] = host
        }
        // Include this device itself.
        if found[ip] == nil { found[ip] = Host(address: ip, name: "this device", foundBy: "self", openPorts: [], latencyMS: 0) }

        await withTaskGroup(of: (String, String?).self) { group in
            for address in found.keys where found[address]?.name == nil {
                group.addTask { (address, reverseName(address)) }
            }
            for await (address, name) in group { found[address]?.name = name }
        }
        if probePorts {
            let open = await connectAll(Array(found.keys), ports: commonPorts)
            for (address, ports) in open {
                let existing = found[address]?.openPorts ?? []
                found[address]?.openPorts = Array(Set(existing + ports)).sorted()
            }
        }
        return found.values.sorted { sortKey($0.address) < sortKey($1.address) }
    }

    static func table(_ hosts: [Host], subnet: String) -> String {
        func pad(_ text: String, _ width: Int) -> String {
            let clipped = text.count > width - 1 ? String(text.prefix(width - 2)) + "…" : text
            return clipped.padding(toLength: width, withPad: " ", startingAt: 0)
        }
        var lines = ["# \(hosts.count) devices on \(subnet)",
                     pad("IP", 15) + pad("NAME", 18) + pad("FOUND", 9) + pad("PING", 7) + "PORTS"]
        for host in hosts {
            lines.append(pad(host.address, 15) + pad(host.name ?? "-", 18) + pad(host.foundBy, 9)
                         + pad(host.latencyMS.map { String(format: "%.0fms", $0) } ?? "-", 7)
                         + (host.openPorts.isEmpty ? "-" : host.openPorts.map(String.init).joined(separator: ",")))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func sortKey(_ address: String) -> UInt32 {
        address.split(separator: ".").compactMap { UInt32($0) }.reduce(0) { $0 << 8 | $1 }
    }

    // MARK: ICMP

    private static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count { sum += UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1]); i += 2 }
        if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum)
    }

    /// Sends one echo request to every target and collects replies for ~1.5 s.
    private static func pingSweep(_ targets: [String]) -> [String: Double] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return [:] }
        defer { close(fd) }
        var sent: [String: Date] = [:]
        let identifier = UInt16(truncatingIfNeeded: getpid())
        for (index, target) in targets.enumerated() {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            guard inet_pton(AF_INET, target, &addr.sin_addr) == 1 else { continue }
            var packet: [UInt8] = [8, 0, 0, 0, UInt8(identifier >> 8), UInt8(identifier & 0xFF),
                                   UInt8(index >> 8 & 0xFF), UInt8(index & 0xFF)] + Array("pocketbox".utf8)
            let sum = checksum(packet)
            packet[2] = UInt8(sum >> 8)
            packet[3] = UInt8(sum & 0xFF)
            _ = withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            sent[target] = Date()
            if index % 64 == 63 { usleep(2000) }
        }
        var replies: [String: Double] = [:]
        let deadline = Date().addingTimeInterval(1.5)
        var buffer = [UInt8](repeating: 0, count: 1500)
        while Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remaining = Int32(max(1, deadline.timeIntervalSinceNow * 1000))
            guard poll(&pfd, 1, remaining) > 0 else { break }
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard received > 0 else { continue }
            // Darwin hands back the IP header first; the ICMP type follows it.
            let headerLength = buffer[0] >> 4 == 4 ? Int(buffer[0] & 0x0F) * 4 : 0
            guard received > headerLength, buffer[headerLength] == 0 else { continue }  // 0 = echo reply
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &text, socklen_t(text.count))
            let address = String(cString: text)
            if let start = sent[address], replies[address] == nil {
                replies[address] = Date().timeIntervalSince(start) * 1000
            }
        }
        return replies
    }

    // MARK: TCP

    /// Non-blocking connects; returns the first port that answered (open or refused both prove a host).
    private static func connectSweep(_ targets: [String], ports: [Int]) async -> [String: Int] {
        var result: [String: Int] = [:]
        for chunk in stride(from: 0, to: targets.count, by: 128).map({ Array(targets[$0..<min($0 + 128, targets.count)]) }) {
            let probes = chunk.flatMap { address in ports.map { (address, $0) } }
            for (address, port, _) in probe(probes, timeout: 0.6, countRefusedAsAlive: true) where result[address] == nil {
                result[address] = port
            }
        }
        return result
    }

    private static func connectAll(_ targets: [String], ports: [Int]) async -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        let probes = targets.flatMap { address in ports.map { (address, $0) } }
        for chunk in stride(from: 0, to: probes.count, by: 400).map({ Array(probes[$0..<min($0 + 400, probes.count)]) }) {
            for (address, port, open) in probe(chunk, timeout: 0.8, countRefusedAsAlive: false) where open {
                result[address, default: []].append(port)
            }
        }
        return result
    }

    /// Returns (address, port, open) for every probe that got an answer.
    private static func probe(_ probes: [(String, Int)], timeout: Double, countRefusedAsAlive: Bool) -> [(String, Int, Bool)] {
        var sockets: [(Int32, String, Int)] = []
        for (address, port) in probes {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(port).bigEndian)
            inet_pton(AF_INET, address, &addr.sin_addr)
            let rc = withUnsafePointer(to: &addr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            if rc == 0 || errno == EINPROGRESS {
                sockets.append((fd, address, port))
            } else {
                close(fd)
            }
        }
        defer { sockets.forEach { close($0.0) } }
        var answered: [(String, Int, Bool)] = []
        var waiting = sockets
        let deadline = Date().addingTimeInterval(timeout)
        while !waiting.isEmpty && Date() < deadline {
            var fds = waiting.map { pollfd(fd: $0.0, events: Int16(POLLOUT), revents: 0) }
            let ready = poll(&fds, nfds_t(fds.count), Int32(max(1, deadline.timeIntervalSinceNow * 1000)))
            guard ready > 0 else { break }
            var still: [(Int32, String, Int)] = []
            for (index, entry) in waiting.enumerated() {
                guard fds[index].revents != 0 else { still.append(entry); continue }
                var error: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(entry.0, SOL_SOCKET, SO_ERROR, &error, &length)
                if error == 0 {
                    answered.append((entry.1, entry.2, true))
                } else if error == ECONNREFUSED && countRefusedAsAlive {
                    answered.append((entry.1, entry.2, false))
                }
            }
            waiting = still
        }
        return answered
    }

    // MARK: Names

    private static func reverseName(_ address: String) -> String? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, address, &addr.sin_addr) == 1 else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let rc = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
            }
        }
        guard rc == 0 else { return nil }
        let name = String(cString: host)
        return name.hasSuffix(".") ? String(name.dropLast()) : name
    }
}
