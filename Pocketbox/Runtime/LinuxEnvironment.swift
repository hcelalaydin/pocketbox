import Foundation
import Observation
import UIKit

/// Owns the lifecycle of the Linux system: unpack on first run, boot, and
/// starting processes. One per app process (the kernel cannot be restarted
/// in-process, so "restart Linux" means relaunching the app).
@Observable
final class LinuxEnvironment {
    enum Phase: Equatable {
        case idle
        case unpacking(progress: Double, message: String)
        case booting
        case running
        case failed(String)

        var isRunning: Bool { self == .running }
    }

    private(set) var phase: Phase = .idle
    private(set) var alpineVersion: String = ""
    /// Set when the kernel died during the previous launch.
    var lastCrashMessage: String?

    let settings: EnvironmentSettings
    /// Extra host folders mounted into Linux (guest path -> host URL), set before start().
    var extraMounts: [String: URL] = [:]

    init(settings: EnvironmentSettings) {
        self.settings = settings
        lastCrashMessage = PBRuntime.takeLastFatalMessage()
    }

    nonisolated static let projectsMountPoint = "/root/projects"
    nonisolated static let home = "/root"
    static let resetFlagKey = "pocketbox.resetSystemOnNextLaunch"

    var hostname: String {
        Formatting.sanitizedHostname(UserDefaults.standard.string(forKey: "pocketbox.hostname") ?? "pocketbox")
    }

    /// bash once a recipe has installed it, busybox sh until then.
    var loginShell: String {
        FileManager.default.fileExists(atPath: AppPaths.defaultRootData.appending(path: "bin/bash").path)
            ? "/bin/bash" : "/bin/sh"
    }

    // MARK: Start

    func start() {
        guard phase == .idle || {
            if case .failed = phase { return true } else { return false }
        }() else { return }

        if UserDefaults.standard.bool(forKey: Self.resetFlagKey) {
            try? FileManager.default.removeItem(at: AppPaths.defaultRoot)
            UserDefaults.standard.set(false, forKey: Self.resetFlagKey)
        }

        let root = AppPaths.defaultRoot
        let hostname = hostname
        let projects = AppPaths.projects
        let version = "Pocketbox \(Bundle.main.shortVersion) (ios-linuxkit)"
        let guest = GuestFiles.all(hostname: hostname)
        let mounts = extraMounts

        phase = .booting
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                if let restoreError = SnapshotRestore.applyIfPending() {
                    await MainActor.run { self?.lastCrashMessage = restoreError }
                }
                let needsImport = !FileManager.default.fileExists(atPath: root.appending(path: "meta.db").path)
                if needsImport {
                    await MainActor.run { self?.phase = .unpacking(progress: 0, message: "Preparing Linux") }
                    guard let archive = AppPaths.bundledRootArchive else {
                        throw NSError(domain: "Pocketbox", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "The Linux system image is missing from the app bundle."])
                    }
                    try PBRuntime.shared().importRootArchive(archive, toDirectory: root) { fraction, message in
                        Task { @MainActor in
                            self?.phase = .unpacking(progress: fraction, message: message.isEmpty ? "Unpacking Linux" : message)
                        }
                    }
                    await MainActor.run { self?.phase = .booting }
                }
                let config = PBBootConfiguration()
                config.rootDirectory = root
                config.projectsDirectory = projects
                config.projectsMountPoint = Self.projectsMountPoint
                config.hostname = hostname
                config.versionString = version
                config.files = guest.files
                config.fileModes = guest.modes
                config.extraMounts = mounts
                try PBRuntime.shared().boot(with: config)
                let release = (try? String(contentsOf: root.appending(path: "data/etc/alpine-release"), encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                await MainActor.run {
                    self?.alpineVersion = release
                    self?.phase = .running
                }
            } catch {
                await MainActor.run { self?.phase = .failed(error.localizedDescription) }
            }
        }
    }

    /// Deletes the Linux system on the next launch (projects are kept).
    func scheduleReset() {
        UserDefaults.standard.set(true, forKey: Self.resetFlagKey)
    }

    // MARK: Processes

    /// Environment for a new interactive session: defaults, then the user's
    /// variables, then secrets from the Keychain.
    func sessionEnvironment(startDirectory: String?, extra: [String: String] = [:]) -> [String] {
        var env: [String: String] = [
            "TERM": "xterm-256color",
            "COLORTERM": "truecolor",
            "HOME": Self.home,
            "USER": "root",
            "LOGNAME": "root",
            "SHELL": loginShell,
            "PATH": "/root/.local/bin:/root/.npm-global/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
            "LANG": "C.UTF-8",
            "PYTHONMALLOC": "malloc",
            "BROWSER": "pocketbox-open",
            "POCKETBOX": "1",
        ]
        env["PB_START_DIR"] = startDirectory ?? Self.projectsMountPoint
        for variable in settings.variables where !variable.name.isEmpty {
            if variable.isSecret {
                if let value = Keychain.get(variable.keychainKey) { env[variable.name] = value }
            } else {
                env[variable.name] = variable.value
            }
        }
        env.merge(extra) { _, new in new }
        return env.map { "\($0.key)=\($0.value)" }.sorted()
    }

    /// Starts a login shell, optionally running `command` first.
    func spawnShell(command: String?, startDirectory: String?, columns: Int, rows: Int,
                    extraEnvironment: [String: String] = [:]) throws -> PBTerminalChannel {
        let shell = loginShell
        var argv = [shell, "-l"]
        if let command, !command.isEmpty {
            // Run the command inside a login shell, then stay in an interactive shell.
            argv = [shell, "-lc", "\(command)\nexec \(shell) -l"]
        }
        return try PBRuntime.shared().spawn(argv,
                                            environment: sessionEnvironment(startDirectory: startDirectory, extra: extraEnvironment),
                                            columns: Int32(columns), rows: Int32(rows))
    }

    func writeGuestFile(_ path: String, text: String, mode: Int32 = 0o644) throws {
        try PBRuntime.shared().writeGuestFile(path, contents: Data(text.utf8), mode: mode)
    }

    /// Maps a guest path inside ~/projects to the host URL (for Files / Share).
    func hostURL(forGuestPath path: String) -> URL? {
        let mount = Self.projectsMountPoint
        if path == mount { return AppPaths.projects }
        guard path.hasPrefix(mount + "/") else { return nil }
        // The path comes from terminal output (OSC 7), so a program controls it:
        // no "." or ".." components, and no links leading out of Projects.
        let components = path.dropFirst(mount.count + 1).split(separator: "/", omittingEmptySubsequences: true)
        guard !components.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let url = AppPaths.projects.appending(path: components.joined(separator: "/"))
        return AppPaths.isInside(url, root: AppPaths.projects) ? url : nil
    }

    func guestPath(forHostURL url: URL) -> String? {
        let base = AppPaths.projects.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        if full == base { return Self.projectsMountPoint }
        guard full.hasPrefix(base + "/") else { return nil }
        return Self.projectsMountPoint + "/" + full.dropFirst(base.count + 1)
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    var buildNumber: String { infoDictionary?["CFBundleVersion"] as? String ?? "0" }
}
