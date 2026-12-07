import Foundation
import Observation
import Network

/// Watches for dev servers. Guest sockets are real host sockets, so a server
/// listening on 127.0.0.1:5173 inside Linux is reachable from Safari at
/// http://localhost:5173 with no forwarding.
@Observable
final class PortMonitor {
    struct Port: Identifiable, Hashable {
        let port: Int
        let addresses: [String]
        let allInterfaces: Bool
        let firstSeen: Date
        var id: Int { port }

        var localURL: URL { URL(string: "http://localhost:\(port)")! }

        func lanURL(ip: String?) -> URL? {
            guard allInterfaces, let ip else { return nil }
            return URL(string: "http://\(ip):\(port)")
        }

        /// A guess at what is listening, from well-known dev ports.
        var hint: String? {
            switch port {
            case 3000: "Node / Next.js / React"
            case 4173: "Vite preview"
            case 4200: "Angular"
            case 5000, 5001: "Flask"
            case 5173, 5174: "Vite"
            case 8000: "Python / Django / FastAPI"
            case 8080: "HTTP server"
            case 8888: "Jupyter"
            case 1313: "Hugo"
            case 4000: "Jekyll / Phoenix"
            default: nil
            }
        }
    }

    nonisolated struct RefreshGate {
        private var isRefreshing = false
        private var lastStart: ContinuousClock.Instant?

        mutating func begin(at now: ContinuousClock.Instant) -> Bool {
            guard !isRefreshing else { return false }
            // Leave time for in-progress TCP connects to drop out of the candidate set.
            if let lastStart, lastStart.duration(to: now) < .milliseconds(1500) { return false }
            lastStart = now
            isRefreshing = true
            return true
        }

        mutating func finish() {
            isRefreshing = false
        }
    }

    private(set) var ports: [Port] = []
    /// A newly opened port, cleared after the UI has shown it.
    var announcement: Port?
    private(set) var wifiAddress: String?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var refreshGate = RefreshGate()
    @ObservationIgnored private var firstSeen: [Int: Date] = [:]
    /// Ports seen once; confirmed on the next scan (filters connects in progress).
    @ObservationIgnored private var candidates: Set<Int> = []
    @ObservationIgnored var onNewPort: ((Port) -> Void)?

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard refreshGate.begin(at: .now) else { return }
        Task.detached(priority: .utility) {
            let sockets = PBRuntime.listeningSockets().map { ($0.port, $0.address, $0.allInterfaces) }
            let ip = Self.currentWiFiAddress()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.apply(sockets, ip: ip)
                self.refreshGate.finish()
            }
        }
    }

    private func apply(_ sockets: [(Int32, String, Bool)], ip: String?) {
        wifiAddress = ip
        var grouped: [Int: (addresses: [String], all: Bool)] = [:]
        for (port, address, all) in sockets {
            var entry = grouped[Int(port)] ?? ([], false)
            entry.addresses.append(address)
            entry.all = entry.all || all
            grouped[Int(port)] = entry
        }
        let now = Date()
        var updated: [Port] = []
        let previousCandidates = candidates
        candidates = []
        for (port, entry) in grouped {
            guard firstSeen[port] != nil || previousCandidates.contains(port) else {
                candidates.insert(port)
                continue
            }
            let isNew = firstSeen[port] == nil
            let seen = firstSeen[port] ?? now
            firstSeen[port] = seen
            let item = Port(port: port, addresses: entry.addresses.sorted(), allInterfaces: entry.all, firstSeen: seen)
            updated.append(item)
            // Ephemeral ports are usually helpers (login callbacks, debuggers): list them quietly.
            if isNew && port < 49152 {
                announcement = item
                onNewPort?(item)
            }
        }
        for port in firstSeen.keys where grouped[port] == nil { firstSeen[port] = nil }
        updated.sort { $0.port < $1.port }
        if updated != ports { ports = updated }
    }

    nonisolated static func currentWiFiAddress() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len),
                           &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
}
