import Foundation
import Observation
import Network

/// A small request/response channel between Linux and the app that does not
/// depend on a terminal. A host folder is mounted at /run/pocketbox:
///
///   network, network.txt      written by the app (current IP, subnet, gateway, DNS)
///   requests/<id>.req         written by `pocketbox-request` (one argument per line)
///   responses/<id>.out        written by the app, read and deleted by the script
///
/// This is how tools started by an AI agent (which have no terminal of their
/// own) can open links, post notifications and discover devices.
@Observable
final class GuestBridge {
    nonisolated static let guestPath = "/run/pocketbox"

    private(set) var network = NetworkSnapshot(interfaces: [], gateway: nil, dns: [])

    @ObservationIgnored var onOpenURL: ((URL) -> Void)?
    @ObservationIgnored var onNotify: ((String, String) -> Void)?
    @ObservationIgnored var onNetworkChange: (() -> Void)?
    /// Asks the user before a Linux program reads the local network (App Review 4.7.3).
    /// Returns true when the user allows it.
    @ObservationIgnored var askConsent: ((_ title: String, _ message: String) async -> Bool)?
    @ObservationIgnored let discovery: DeviceDiscovery

    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let networkQueue = DispatchQueue(label: "dev.pocketbox.network-snapshot", qos: .utility)

    init(discovery: DeviceDiscovery) {
        self.discovery = discovery
    }

    nonisolated static var hostDirectory: URL { AppPaths.ensure(AppPaths.support.appending(path: "run", directoryHint: .isDirectory)) }
    // Linux can replace these with links; BridgeFiles never follows them.
    private var requests: URL { Self.hostDirectory.appending(path: "requests", directoryHint: .isDirectory) }
    private var responses: URL { Self.hostDirectory.appending(path: "responses", directoryHint: .isDirectory) }
    /// At most this many requests are handled at once; more get "busy".
    private static let maxInFlight = 16

    /// Prepares the folder before Linux boots (stale requests from a previous run are dropped).
    func prepare() {
        BridgeFiles.clearDirectory(requests)
        BridgeFiles.clearDirectory(responses)
        refreshNetwork()
    }

    func start() {
        guard source == nil else { return }
        BridgeFiles.ensureRealDirectory(requests)
        let fd = open(requests.path, O_EVTONLY | O_NOFOLLOW)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.poll() } }
            source.setCancelHandler { close(fd) }
            source.resume()
            self.source = source
        }
        // Belt and braces: directory events can be coalesced away.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in
                self?.onNetworkChange?()
                self?.refreshNetwork()
            }
        }
        pathMonitor.start(queue: .global(qos: .utility))
    }

    // MARK: Network file

    func refreshNetwork() {
        enqueueNetworkRefresh()
    }

    private func networkSnapshot() async -> NetworkSnapshot {
        await withCheckedContinuation { continuation in
            enqueueNetworkRefresh { snapshot in continuation.resume(returning: snapshot) }
        }
    }

    private func enqueueNetworkRefresh(completion: (@Sendable (NetworkSnapshot) -> Void)? = nil) {
        networkQueue.async { [weak self] in
            let snapshot = NetworkSnapshot.current(gateway: PBRuntime.defaultGatewayIPv4(), dns: Self.resolvers())
            let directory = Self.hostDirectory
            BridgeFiles.writeAtomically(Data(snapshot.shellEnvironment.utf8), to: directory, name: "network")
            BridgeFiles.writeAtomically(Data(snapshot.summary.utf8), to: directory, name: "network.txt")
            DispatchQueue.main.async { [weak self] in
                if self?.network != snapshot { self?.network = snapshot }
                completion?(snapshot)
            }
        }
    }

    /// Name servers Linux uses (the file the runtime writes at boot and on network changes).
    nonisolated static func resolvers() -> [String] {
        let url = AppPaths.defaultRootData.appending(path: "etc/resolv.conf")
        guard let data = BridgeFiles.readRegularFile(url), let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ")
            return parts.count >= 2 && parts[0] == "nameserver" ? String(parts[1]) : nil
        }
    }

    // MARK: Requests

    private func poll() {
        guard BridgeFiles.ensureRealDirectory(requests),
              let names = try? FileManager.default.contentsOfDirectory(atPath: requests.path) else { return }
        for name in names where name.hasSuffix(".req") {
            let file = requests.appending(path: name)
            let id = String(name.dropLast(4))
            guard !inFlight.contains(id) else { continue }
            // Read without following links, then remove the entry (a link is
            // removed itself, never its target).
            let data = BridgeFiles.readRegularFile(file)
            unlink(file.path)
            guard BridgeFiles.isValidID(id) else { continue }
            guard let data, let text = String(data: data, encoding: .utf8) else {
                respond(id: id, text: "error: request must be a text file under \(BridgeFiles.maxRequestBytes / 1024) KB\n")
                continue
            }
            guard inFlight.count < Self.maxInFlight else {
                respond(id: id, text: "error: busy, too many requests at once; try again\n")
                continue
            }
            inFlight.insert(id)
            let args = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            Task { [weak self] in
                let reply = await self?.handle(args) ?? ""
                self?.respond(id: id, text: reply)
            }
        }
    }

    private func handle(_ args: [String]) async -> String {
        guard let command = args.first?.trimmingCharacters(in: .whitespaces) else { return "error: empty request\n" }
        switch command {
        case "open":
            guard args.count > 1, let url = URL(string: args[1].trimmingCharacters(in: .whitespaces)),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return "error: only http(s) URLs\n" }
            onOpenURL?(url)
            return "ok\n"
        case "notify":
            onNotify?(args.count > 1 ? args[1] : "Pocketbox", args.count > 2 ? args[2] : "")
            return "ok\n"
        case "discover":
            guard await consent("Allow a Linux program to list devices on your network?",
                                "It will see the names and addresses of devices that announce themselves with Bonjour, such as printers, TVs and computers.")
            else { return Self.denied }
            let seconds = Double(args.count > 1 ? args[1] : "") ?? 4
            let devices = await discovery.scan(seconds: seconds)
            return DeviceDiscovery.table(devices)
        case "net":
            return await networkSnapshot().summary
        case "scan":
            let subnet = network.primary?.subnet ?? "your Wi-Fi network"
            guard await consent("Allow a Linux program to scan your network?",
                                "It will see which devices answer on \(subnet)" + (args.dropFirst().contains("ports") ? ", and their open ports." : "."))
            else { return Self.denied }
            return await scanText(probePorts: args.dropFirst().contains("ports"))
        case "ping":
            return "pong\n"
        default:
            return "error: unknown request \(command)\n"
        }
    }

    private static let denied = "Not allowed: you chose Don't Allow in Pocketbox. Run the command again to be asked again.\n"

    private func consent(_ title: String, _ message: String) async -> Bool {
        guard let askConsent else { return true }
        return await askConsent(title, message)
    }

    /// Native LAN sweep plus Bonjour names; also used by the Dashboard.
    func scanLAN(probePorts: Bool) async -> (hosts: [LANScanner.Host], interface: NetworkSnapshot.Interface)? {
        guard !Task.isCancelled else { return nil }
        let snapshot = await networkSnapshot()
        guard !Task.isCancelled, let primary = snapshot.primary, network.primary == primary else { return nil }
        let bonjour = await discovery.scan(seconds: 3)
        guard !Task.isCancelled, network.primary == primary else { return nil }
        let hosts = await LANScanner.scan(ip: primary.address, prefix: primary.prefixLength, probePorts: probePorts, bonjour: bonjour)
        guard !Task.isCancelled, network.primary == primary else { return nil }
        return (hosts, primary)
    }

    private func scanText(probePorts: Bool) async -> String {
        guard let result = await scanLAN(probePorts: probePorts) else {
            return "No local network connection (Wi-Fi off?). Cellular networks cannot be scanned.\n"
        }
        var text = LANScanner.table(result.hosts, subnet: result.interface.subnet)
        if result.hosts.count <= 1 {
            text += "Only this device answered. If you expected more, allow Pocketbox in Settings > Privacy & Security > Local Network.\n"
        }
        return text
    }

    private func respond(id: String, text: String) {
        inFlight.remove(id)
        BridgeFiles.writeAtomically(Data(text.utf8), to: responses, name: "\(id).out")
    }
}
