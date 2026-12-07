import Foundation
import os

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

        var browserURL: URL? {
            if openPorts.isEmpty || openPorts.contains(80) { return URL(string: "http://\(address)") }
            if openPorts.contains(443) { return URL(string: "https://\(address)") }
            if openPorts.contains(8080) { return URL(string: "http://\(address):8080") }
            return nil
        }
    }

    static let discoveryPorts = [80, 443, 22, 445, 62078, 8080, 554, 7000]
    static let commonPorts = [21, 22, 23, 53, 80, 81, 139, 443, 445, 548, 554, 631, 1883, 3000, 3389, 5000, 5173, 5900,
                              7000, 8000, 8008, 8080, 8081, 8123, 8443, 8888, 9000, 9100, 32400, 62078]

    // Share the socket budget across Dashboard windows and guest requests.
    private static let socketQueue = DispatchQueue(label: "dev.pocketbox.lan-scan.sockets", qos: .utility)
    private static let maxProbeSockets = 64
    private static let maxDNSLookups = 4
    private static let dnsQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = maxDNSLookups
        return queue
    }()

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
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await scan(ip: ip, prefix: prefix, probePorts: probePorts, bonjour: bonjour,
                       isCancelled: { cancelled.withLock { $0 } })
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private static func scan(ip: String, prefix: Int, probePorts: Bool, bonjour: [DeviceDiscovery.Device],
                             isCancelled: @escaping @Sendable () -> Bool) async -> [Host] {
        guard !Task.isCancelled else { return [] }
        let targets = hosts(ip: ip, prefix: prefix)
        var found: [String: Host] = [:]

        let replies = await onSocketQueue { pingSweep(targets, isCancelled: isCancelled) }
        guard !Task.isCancelled else { return [] }
        for (address, latency) in replies {
            found[address] = Host(address: address, name: nil, foundBy: "ping", openPorts: [], latencyMS: latency)
        }
        let silent = targets.filter { found[$0] == nil }
        let responding = await connectSweep(silent, isCancelled: isCancelled)
        guard !Task.isCancelled else { return [] }
        for (address, answer) in responding {
            found[address] = Host(address: address, name: nil, foundBy: "tcp/\(answer.port)",
                                  openPorts: answer.open ? [answer.port] : [], latencyMS: nil)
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

        let unnamed = found.values.filter { $0.name == nil }.map(\.address)
        for start in stride(from: 0, to: unnamed.count, by: maxDNSLookups) {
            guard !Task.isCancelled else { return [] }
            let end = min(start + maxDNSLookups, unnamed.count)
            await withTaskGroup(of: (String, String?).self) { group in
                for address in unnamed[start..<end] {
                    group.addTask { (address, await resolveName(address, isCancelled: isCancelled)) }
                }
                for await (address, name) in group { found[address]?.name = name }
            }
        }
        guard !Task.isCancelled else { return [] }
        if probePorts {
            let open = await connectAll(Array(found.keys), isCancelled: isCancelled)
            guard !Task.isCancelled else { return [] }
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

    private static func onSocketQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            socketQueue.async { continuation.resume(returning: work()) }
        }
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
    private static func pingSweep(_ targets: [String], isCancelled: () -> Bool) -> [String: Double] {
        guard !targets.isEmpty, !isCancelled() else { return [:] }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return [:] }
        defer { close(fd) }
        var sent: [String: Date] = [:]
        let identifier = UInt16(truncatingIfNeeded: getpid())
        for (index, target) in targets.enumerated() {
            guard !isCancelled() else { return [:] }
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
        while !isCancelled(), Date() < deadline {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let waitMS = Int32(min(100, max(1, deadline.timeIntervalSinceNow * 1000)))
            let ready = poll(&pfd, 1, waitMS)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0, pfd.revents & Int16(POLLIN) != 0 else { break }
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, MSG_DONTWAIT, $0, &length)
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

    /// Non-blocking connects. Prefer an open port, but a refusal also proves a host is there.
    private static func connectSweep(_ targets: [String], isCancelled: @escaping @Sendable () -> Bool) async -> [String: (port: Int, open: Bool)] {
        guard !targets.isEmpty, !isCancelled() else { return [:] }
        let probes = targets.flatMap { address in discoveryPorts.map { (address, $0) } }
        let answers = await onSocketQueue {
            // At 64 sockets, 50 ms per probe gives a silent /24 about 1.6 s of socket waits.
            // The ping sweep has already sent traffic to each address before we connect.
            probe(probes[...], timeoutMS: 50, countRefusedAsAlive: true, isCancelled: isCancelled)
        }
        var result: [String: (port: Int, open: Bool)] = [:]
        for (address, port, open) in answers where result[address] == nil || (open && result[address]?.open == false) {
            result[address] = (port, open)
        }
        return result
    }

    private static func connectAll(_ targets: [String], isCancelled: @escaping @Sendable () -> Bool) async -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        let probes = targets.flatMap { address in commonPorts.map { (address, $0) } }
        for start in stride(from: 0, to: probes.count, by: maxProbeSockets) {
            guard !Task.isCancelled else { break }
            let batch = probes[start..<min(start + maxProbeSockets, probes.count)]
            let answers = await onSocketQueue {
                probe(batch, timeoutMS: 800, countRefusedAsAlive: false, isCancelled: isCancelled)
            }
            for (address, port, open) in answers where open {
                result[address, default: []].append(port)
            }
        }
        return result
    }

    /// Round up to the next millisecond and recheck cancellation at least every 100 ms.
    static func pollTimeoutMS(now: UInt64, deadline: UInt64) -> Int32 {
        guard now < deadline else { return 0 }
        let remainingNS = min(deadline - now, 100_000_000)
        return Int32((remainingNS + 999_999) / 1_000_000)
    }

    private struct PendingProbe {
        let fd: Int32
        let address: String
        let port: Int
        let deadline: UInt64
    }

    /// Returns (address, port, open) for every probe that got an answer.
    private static func probe(_ probes: ArraySlice<(String, Int)>, timeoutMS: Int, countRefusedAsAlive: Bool,
                              isCancelled: () -> Bool) -> [(String, Int, Bool)] {
        var waiting: [PendingProbe] = []
        defer { waiting.forEach { close($0.fd) } }
        var answered: [(String, Int, Bool)] = []
        var next = probes.startIndex
        while next < probes.endIndex || !waiting.isEmpty {
            guard !isCancelled() else { return [] }
            while waiting.count < maxProbeSockets, next < probes.endIndex {
                guard !isCancelled() else { return [] }
                let fd = socket(AF_INET, SOCK_STREAM, 0)
                // Under descriptor pressure, wait for an active probe to release a slot.
                if fd < 0, !waiting.isEmpty, errno == EMFILE || errno == ENFILE { break }
                let (address, port) = probes[next]
                next += 1
                guard fd >= 0 else { continue }
                let flags = fcntl(fd, F_GETFL)
                guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                    close(fd)
                    continue
                }
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = in_port_t(UInt16(port).bigEndian)
                guard inet_pton(AF_INET, address, &addr.sin_addr) == 1 else {
                    close(fd)
                    continue
                }
                let deadline = DispatchTime.now() + .milliseconds(timeoutMS)
                let rc = withUnsafePointer(to: &addr) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
                }
                let status = rc == 0 ? 0 : errno
                if status == EINPROGRESS {
                    waiting.append(PendingProbe(fd: fd, address: address, port: port, deadline: deadline.uptimeNanoseconds))
                    continue
                }
                close(fd)
                if status == 0 || (status == ECONNREFUSED && countRefusedAsAlive) {
                    answered.append((address, port, status == 0))
                }
            }

            // Entries are appended in deadline order, including when the window refills.
            guard let oldest = waiting.first else { break }
            var fds = waiting.map { pollfd(fd: $0.fd, events: Int16(POLLOUT), revents: 0) }
            let waitMS = pollTimeoutMS(now: DispatchTime.now().uptimeNanoseconds, deadline: oldest.deadline)
            let ready = poll(&fds, nfds_t(fds.count), waitMS)
            if ready < 0 && errno == EINTR { continue }
            guard ready >= 0 else { break }
            let now = DispatchTime.now().uptimeNanoseconds
            var still: [PendingProbe] = []
            for (entry, pfd) in zip(waiting, fds) {
                guard pfd.revents != 0 else {
                    if now < entry.deadline {
                        still.append(entry)
                    } else {
                        close(entry.fd)
                    }
                    continue
                }
                var error: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                let rc = getsockopt(entry.fd, SOL_SOCKET, SO_ERROR, &error, &length)
                close(entry.fd)
                if rc == 0, error == 0 || (error == ECONNREFUSED && countRefusedAsAlive) {
                    answered.append((entry.address, entry.port, error == 0))
                }
            }
            waiting = still
        }
        return answered
    }

    // MARK: Names

    private static func resolveName(_ address: String, isCancelled: @escaping @Sendable () -> Bool) async -> String? {
        await withCheckedContinuation { continuation in
            dnsQueue.addOperation {
                continuation.resume(returning: isCancelled() ? nil : reverseName(address))
            }
        }
    }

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
