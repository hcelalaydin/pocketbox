import Foundation

/// The host's network as Linux tools would want to see it. iOS does not let
/// the guest read the routing table, so the app collects this and hands it to
/// Linux through /run/pocketbox/network (see GuestBridge).
nonisolated struct NetworkSnapshot: Equatable, Sendable {
    struct Interface: Equatable, Sendable, Identifiable {
        enum Kind: String, Sendable { case wifi, ethernet, cellular, vpn, hotspot, other }
        let name: String
        let address: String
        let netmask: String
        let kind: Kind
        var id: String { name + address }

        var prefixLength: Int {
            netmask.split(separator: ".").compactMap { UInt8($0) }.reduce(0) { $0 + $1.nonzeroBitCount }
        }

        /// e.g. 192.168.1.0/24
        var subnet: String {
            let a = address.split(separator: ".").compactMap { UInt8($0) }
            let m = netmask.split(separator: ".").compactMap { UInt8($0) }
            guard a.count == 4, m.count == 4 else { return address }
            return zip(a, m).map { String($0 & $1) }.joined(separator: ".") + "/\(prefixLength)"
        }

        var label: String {
            switch kind {
            case .wifi: "Wi-Fi"
            case .ethernet: "Ethernet"
            case .cellular: "Cellular"
            case .vpn: "VPN"
            case .hotspot: "Personal Hotspot"
            case .other: name
            }
        }
    }

    var interfaces: [Interface]
    var gateway: String?
    var dns: [String]

    /// The interface a LAN scan should use: Wi-Fi first, then wired, then anything private.
    var primary: Interface? {
        interfaces.first { $0.kind == .wifi } ?? interfaces.first { $0.kind == .ethernet }
            ?? interfaces.first { $0.kind == .hotspot } ?? interfaces.first { $0.kind == .other }
    }

    var isOnLocalNetwork: Bool { primary != nil }

    static func kind(for name: String, address: String) -> Interface.Kind {
        if name.hasPrefix("pdp_ip") { return .cellular }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp") { return .vpn }
        if name.hasPrefix("bridge") || name.hasPrefix("ap") { return .hotspot }
        if name == "en0" { return .wifi }
        if name.hasPrefix("en") { return .ethernet }
        return .other
    }

    static func current(gateway: String?, dns: [String]) -> NetworkSnapshot {
        var result: [Interface] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&pointer) == 0, let first = pointer {
            defer { freeifaddrs(pointer) }
            for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let ifa = item.pointee
                guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                      (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
                let name = String(cString: ifa.ifa_name)
                let address = numericHost(addr)
                let mask = ifa.ifa_netmask.map(numericHost) ?? "255.255.255.0"
                guard !address.isEmpty, !address.hasPrefix("169.254.") else { continue }
                result.append(Interface(name: name, address: address, netmask: mask, kind: kind(for: name, address: address)))
            }
        }
        return NetworkSnapshot(interfaces: result, gateway: gateway, dns: dns)
    }

    private static func numericHost(_ sa: UnsafeMutablePointer<sockaddr>) -> String {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return "" }
        return String(cString: host)
    }

    /// Shell-sourceable form for scripts: `. /run/pocketbox/network`.
    var shellEnvironment: String {
        var lines = ["# Written by Pocketbox. Source it: . /run/pocketbox/network"]
        if let primary {
            lines += ["PB_NET_IFACE=\(primary.name)", "PB_NET_KIND=\(primary.kind.rawValue)", "PB_NET_IP=\(primary.address)",
                      "PB_NET_NETMASK=\(primary.netmask)", "PB_NET_PREFIX=\(primary.prefixLength)", "PB_NET_SUBNET=\(primary.subnet)"]
        }
        lines.append("PB_NET_GATEWAY=\(gateway ?? "")")
        lines.append("PB_NET_DNS=\"\(dns.joined(separator: " "))\"")
        lines.append("PB_NET_INTERFACES=\"\(interfaces.map { "\($0.name):\($0.address)/\($0.prefixLength)" }.joined(separator: " "))\"")
        return lines.joined(separator: "\n") + "\n"
    }

    var summary: String {
        var lines: [String] = []
        if interfaces.isEmpty { lines.append("No network connection.") }
        for interface in interfaces {
            lines.append("\(interface.label.padding(toLength: 17, withPad: " ", startingAt: 0)) \(interface.name)  \(interface.address)/\(interface.prefixLength)  (subnet \(interface.subnet))")
        }
        lines.append("Gateway           \(gateway ?? "unknown")")
        lines.append("DNS               \(dns.isEmpty ? "unknown" : dns.joined(separator: ", "))")
        return lines.joined(separator: "\n") + "\n"
    }
}
