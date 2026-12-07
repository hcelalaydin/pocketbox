import Foundation
import Observation

/// Finds devices on the local network through Bonjour (mDNS), the way macOS's
/// `dns-sd` would. Linux tools inside Pocketbox cannot send multicast (that
/// needs an Apple entitlement), so the app browses and hands results to Linux
/// via `pocketbox-discover`. The first scan triggers iOS's Local Network prompt.
@Observable
final class DeviceDiscovery: NSObject {
    nonisolated struct Device: Identifiable, Hashable, Sendable {
        let name: String
        let type: String
        let host: String?
        let addresses: [String]
        let port: Int
        var id: String { name + type }

        var friendlyType: String { DeviceDiscovery.serviceNames[type] ?? type }
        var primaryAddress: String? { addresses.first { !$0.contains(":") } ?? addresses.first }
    }

    /// Service types to browse. Every entry must also be in NSBonjourServices (project.yml).
    nonisolated static let serviceNames: [String: String] = [
        "_http._tcp.": "Web server", "_https._tcp.": "Web server (HTTPS)", "_ssh._tcp.": "SSH",
        "_sftp-ssh._tcp.": "SFTP", "_smb._tcp.": "File sharing (SMB)", "_afpovertcp._tcp.": "File sharing (AFP)",
        "_nfs._tcp.": "NFS", "_adisk._tcp.": "Time Machine disk", "_airplay._tcp.": "AirPlay",
        "_raop._tcp.": "AirPlay audio", "_googlecast._tcp.": "Chromecast", "_spotify-connect._tcp.": "Spotify Connect",
        "_sonos._tcp.": "Sonos", "_ipp._tcp.": "Printer (IPP)", "_ipps._tcp.": "Printer (IPPS)",
        "_printer._tcp.": "Printer (LPD)", "_pdl-datastream._tcp.": "Printer (raw)", "_uscan._tcp.": "Scanner",
        "_scanner._tcp.": "Scanner", "_hap._tcp.": "HomeKit accessory", "_homekit._tcp.": "HomeKit",
        "_matter._tcp.": "Matter device", "_companion-link._tcp.": "Apple device", "_device-info._tcp.": "Device info",
        "_workstation._tcp.": "Computer", "_rfb._tcp.": "Screen sharing (VNC)", "_mqtt._tcp.": "MQTT broker",
        "_home-assistant._tcp.": "Home Assistant", "_esphomelib._tcp.": "ESPHome device", "_octoprint._tcp.": "OctoPrint",
        "_hue._tcp.": "Philips Hue", "_daap._tcp.": "iTunes library", "_amzn-wplay._tcp.": "Amazon device",
        "_androidtvremote2._tcp.": "Android TV", "_ftp._tcp.": "FTP", "_rdp._tcp.": "Remote Desktop",
        "_pocketbox._tcp.": "Pocketbox",
    ]

    private(set) var devices: [Device] = []
    private(set) var isScanning = false
    private(set) var lastScan: Date?
    /// Set when iOS refused browsing (Local Network permission off).
    private(set) var permissionProblem = false

    @ObservationIgnored private var browsers: [NetServiceBrowser] = []
    @ObservationIgnored private var pending: Set<NetService> = []
    @ObservationIgnored private var found: [String: Device] = [:]

    nonisolated static func scanDuration(_ seconds: Double) -> Duration {
        .seconds(seconds.isFinite ? max(1, min(seconds, 30)) : 4)
    }

    /// Browses for `seconds` and returns everything that resolved.
    func scan(seconds: Double = 4) async -> [Device] {
        guard !Task.isCancelled else { return [] }
        let duration = Self.scanDuration(seconds)
        if isScanning {
            try? await Task.sleep(for: duration)
            return devices
        }
        start()
        try? await Task.sleep(for: duration)
        stop()
        return devices
    }

    private func start() {
        isScanning = true
        permissionProblem = false
        found = [:]
        for type in Self.serviceNames.keys {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }

    private func stop() {
        browsers.forEach { $0.stop() }
        browsers.removeAll()
        pending.forEach { $0.stop() }
        pending.removeAll()
        isScanning = false
        lastScan = Date()
        devices = found.values.sorted { ($0.primaryAddress ?? "", $0.name) < ($1.primaryAddress ?? "", $1.name) }
    }

    /// Text table for Linux (`pocketbox-discover`).
    static func table(_ devices: [Device]) -> String {
        guard !devices.isEmpty else {
            return "No Bonjour devices found. If you expected some, check Settings > Privacy & Security > Local Network > Pocketbox.\n"
        }
        var lines = ["IP\tPORT\tTYPE\tNAME\tHOST"]
        for device in devices {
            lines.append([device.primaryAddress ?? "-", String(device.port), device.friendlyType, device.name, device.host ?? "-"].joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func addresses(of service: NetService) -> [String] {
        (service.addresses ?? []).compactMap { data -> String? in
            data.withUnsafeBytes { raw -> String? in
                guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self) else { return nil }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(sa, socklen_t(data.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
                let text = String(cString: host)
                return text.hasPrefix("fe80") ? nil : text
            }
        }
    }
}

extension DeviceDiscovery: NetServiceBrowserDelegate, NetServiceDelegate {
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        pending.insert(service)
        service.resolve(withTimeout: 3)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        permissionProblem = true
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let device = Device(name: sender.name, type: sender.type, host: sender.hostName,
                            addresses: Self.addresses(of: sender), port: sender.port)
        found[device.id] = device
        if isScanning {
            devices = found.values.sorted { ($0.primaryAddress ?? "", $0.name) < ($1.primaryAddress ?? "", $1.name) }
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        pending.remove(sender)
    }
}
