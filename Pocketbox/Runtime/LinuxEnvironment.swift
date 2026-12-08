import Darwin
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

    nonisolated enum PendingSystemChange: Equatable, Sendable {
        case reset
        case restore(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var alpineVersion: String = ""
    private(set) var projectsMountWarning: String?
    /// Set when the kernel died during the previous launch.
    var lastCrashMessage: String? {
        didSet {
            if oldValue != nil, lastCrashMessage == nil { PBRuntime.clearLastFatalMessage() }
        }
    }
    var restoreErrorMessage: String?
    private(set) var pendingSystemChange: PendingSystemChange?
    @ObservationIgnored private(set) var pendingSystemChangeID = UUID()

    let settings: EnvironmentSettings
    private let defaults: UserDefaults
    /// Extra host folders mounted into Linux (guest path -> host URL), set before start().
    var extraMounts: [String: URL] = [:]

    init(settings: EnvironmentSettings, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.defaults = defaults
        lastCrashMessage = PBRuntime.lastFatalMessage()
        if let name = defaults.object(forKey: Self.systemChangeKey) as? String {
            pendingSystemChange = .restore(name)
        } else if defaults.bool(forKey: Self.systemChangeKey) {
            pendingSystemChange = .reset
        } else if let name = defaults.string(forKey: Self.legacyRestoreKey) {
            pendingSystemChange = .restore(name)
        } else if defaults.bool(forKey: Self.legacyResetKey) {
            pendingSystemChange = .reset
        }
    }

    nonisolated static let projectsMountPoint = "/root/projects"
    nonisolated static let home = "/root"
    private static let systemChangeKey = "pocketbox.pendingSystemChange"
    private static let legacyResetKey = "pocketbox.resetSystemOnNextLaunch"
    private static let legacyRestoreKey = "pocketbox.restoreSnapshot"

    var hostname: String {
        Formatting.sanitizedHostname(defaults.string(forKey: "pocketbox.hostname") ?? "pocketbox")
    }

    /// bash once a recipe has installed it, busybox sh until then.
    var loginShell: String {
        FileManager.default.fileExists(atPath: AppPaths.defaultRootData.appending(path: "bin/bash").path)
            ? "/bin/bash" : "/bin/sh"
    }

    var defaultStartDirectory: String {
        projectsMountWarning == nil ? Self.projectsMountPoint : Self.home
    }

    // MARK: Start

    func start() {
        guard phase == .idle || {
            if case .failed = phase { return true } else { return false }
        }() else { return }

        let scheduledChange = phase == .idle ? pendingSystemChange : nil
        let scheduledChangeID = pendingSystemChangeID
        let root = AppPaths.defaultRoot
        let hostname = hostname
        let projects = AppPaths.projects
        let version = "Pocketbox \(Bundle.main.shortVersion) (ios-linuxkit)"
        let guest = GuestFiles.all(hostname: hostname)
        let mounts = extraMounts

        phase = .booting
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let runtime = PBRuntime.shared()
                try runtime.recoverRootDirectory(root)
                let change = await MainActor.run { [weak self] () -> PendingSystemChange? in
                    guard self?.pendingSystemChangeID == scheduledChangeID else { return nil }
                    return scheduledChange
                }
                var appliedChange = change != nil
                if case let .restore(name) = change {
                    do {
                        try SnapshotArchive.restore(named: name, to: root)
                    } catch {
                        let message = "Restoring \(name) failed: \(error.localizedDescription)"
                        await MainActor.run {
                            self?.restoreErrorMessage = message
                            if self?.pendingSystemChangeID == scheduledChangeID {
                                self?.cancelPendingSystemChange()
                            }
                        }
                        appliedChange = false
                        try runtime.recoverRootDirectory(root)
                    }
                }
                let needsImport = change == .reset || !FileManager.default.fileExists(atPath: root.appending(path: "meta.db").path)
                if needsImport {
                    await MainActor.run { self?.phase = .unpacking(progress: 0, message: "Preparing Linux") }
                    guard let archive = AppPaths.bundledRootArchive else {
                        throw NSError(domain: "Pocketbox", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "The Linux system image is missing from the app bundle."])
                    }
                    try runtime.importRootArchive(archive, toDirectory: root) { fraction, message in
                        Task { @MainActor in
                            guard case .unpacking = self?.phase else { return }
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
                try runtime.boot(with: config)
                if appliedChange {
                    let committed = runtime.rootSwapCommitted
                    await MainActor.run {
                        self?.completeSystemChange(id: scheduledChangeID, committed: committed)
                    }
                }
                let release = (try? String(contentsOf: root.appending(path: "data/etc/alpine-release"), encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let projectsMountWarning = runtime.projectsMountWarning
                await MainActor.run {
                    self?.finishBoot(alpineVersion: release, projectsMountWarning: projectsMountWarning)
                }
            } catch {
                await MainActor.run { self?.phase = .failed(error.localizedDescription) }
            }
        }
    }

    func finishBoot(alpineVersion: String, projectsMountWarning: String?) {
        self.alpineVersion = alpineVersion
        self.projectsMountWarning = projectsMountWarning
        phase = .running
    }

    /// Replaces the Linux system with the bundled image on the next launch.
    func scheduleReset() {
        updatePendingSystemChange(.reset)
    }

    func scheduleRestore(_ archive: URL) {
        updatePendingSystemChange(.restore(archive.lastPathComponent))
    }

    func cancelPendingSystemChange() {
        updatePendingSystemChange(nil)
    }

    /// An interrupted boot leaves this request queued for the next launch.
    func completeSystemChange(id: UUID, committed: Bool) {
        guard committed, pendingSystemChangeID == id else { return }
        cancelPendingSystemChange()
    }

    private func updatePendingSystemChange(_ change: PendingSystemChange?) {
        switch change {
        case .reset: defaults.set(true, forKey: Self.systemChangeKey)
        case .restore(let name): defaults.set(name, forKey: Self.systemChangeKey)
        case nil: break
        }
        defaults.removeObject(forKey: Self.legacyResetKey)
        defaults.removeObject(forKey: Self.legacyRestoreKey)
        if change == nil { defaults.removeObject(forKey: Self.systemChangeKey) }
        pendingSystemChangeID = UUID()
        pendingSystemChange = change
    }

    // MARK: Processes

    /// Environment for a new session, including user variables and per-launch overrides.
    func sessionEnvironment(startDirectory: String?, extra: [String: String] = [:],
                            runsCommand: Bool = false) throws -> [String] {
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
        env["PB_START_DIR"] = startDirectory ?? defaultStartDirectory
        for variable in settings.variables where !variable.name.isEmpty {
            if variable.isSecret {
                if let value = Keychain.get(variable.keychainKey) { env[variable.name] = value }
            } else {
                env[variable.name] = variable.value
            }
        }
        env.merge(extra) { _, new in new }
        if let warning = projectsMountWarning {
            if Self.isProjectsPath(startDirectory) || Self.isProjectsPath(env["PB_START_DIR"]) {
                if runsCommand {
                    throw NSError(domain: PBRuntimeErrorDomain, code: PBRuntimeErrorCode.spawnFailed.rawValue,
                                  userInfo: [NSLocalizedDescriptionKey: warning])
                }
                env["PB_START_DIR"] = Self.home
            }
            // The runtime prints the warning in place of the usual Files greeting.
            env["PB_QUIET"] = "1"
        }
        return env.map { "\($0.key)=\($0.value)" }.sorted()
    }

    private static func isProjectsPath(_ path: String?) -> Bool {
        guard let path else { return false }
        return path == projectsMountPoint || path.hasPrefix(projectsMountPoint + "/")
    }

    /// Starts a login shell, optionally running `command` first.
    func spawnShell(command: String?, startDirectory: String?, columns: Int, rows: Int,
                    extraEnvironment: [String: String] = [:]) throws -> PBTerminalChannel {
        let environment = try sessionEnvironment(startDirectory: startDirectory, extra: extraEnvironment,
                                                 runsCommand: command != nil)
        let shell = loginShell
        var argv = [shell, "-l"]
        if let command, !command.isEmpty {
            // Run the command inside a login shell, then stay in an interactive shell.
            argv = [shell, "-lc", "\(command)\nexec \(shell) -l"]
        }
        return try PBRuntime.shared().spawn(argv,
                                            environment: environment,
                                            columns: Int32(columns), rows: Int32(rows))
    }

    func writeGuestFile(_ path: String, text: String, mode: Int32 = 0o644) throws {
        try PBRuntime.shared().writeGuestFile(path, contents: Data(text.utf8), mode: mode)
    }

    func applyHostname(_ hostname: String) throws {
        try PBRuntime.shared().applyHostname(hostname)
    }

    /// Maps a guest path inside ~/projects to the host URL (for Files / Share).
    func hostURL(forGuestPath path: String) -> URL? {
        guard projectsMountWarning == nil else { return nil }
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
        guard projectsMountWarning == nil else { return nil }
        let base = AppPaths.projects.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        if full == base { return Self.projectsMountPoint }
        guard full.hasPrefix(base + "/") else { return nil }
        return Self.projectsMountPoint + "/" + full.dropFirst(base.count + 1)
    }
}

nonisolated enum SnapshotArchive {
    private static let archiveExtension = ".tar.gz"

    static func create(progress: @escaping @Sendable (Double) -> Void) throws {
        let date = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash)
            .time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let name = "pocketbox-" + date.replacingOccurrences(of: ":", with: "")
        _ = try writeSnapshot(named: name, to: AppPaths.snapshots) { staging in
            try PBRuntime.shared().exportRootDirectory(AppPaths.defaultRoot, toArchive: staging) { fraction, _ in
                progress(fraction)
            }
        }
    }

    @discardableResult
    static func importFile(_ source: URL, to directory: URL = AppPaths.snapshots) throws -> URL {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }

        return try writeSnapshot(named: source.lastPathComponent, to: directory) { staging in
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
                do {
                    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true else {
                        throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "Choose a snapshot archive file."])
                    }
                    try FileManager.default.copyItem(at: url, to: staging)
                } catch {
                    copyError = error
                }
            }
            if let error = copyError ?? coordinationError { throw error }
        }
    }

    static func restore(named name: String, to root: URL) throws {
        let archive = AppPaths.snapshots.appending(path: name)
        guard name == archive.lastPathComponent, name.hasSuffix(archiveExtension),
              FileManager.default.fileExists(atPath: archive.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The snapshot was not found."])
        }
        try PBRuntime.shared().importRootArchive(archive, toDirectory: root, progress: nil)
    }

    static func writeSnapshot(named name: String, to directory: URL, writer: (URL) throws -> Void) throws -> URL {
        let files = FileManager.default
        let stage = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                  appropriateFor: directory, create: true)
        defer { try? files.removeItem(at: stage) }
        let stagingFile = stage.appending(path: "archive")
        try writer(stagingFile)

        let target = directory.appending(component: fileName(for: name))
        do {
            try publish(stagingFile, to: target)
            return target
        } catch let error as POSIXError where error.code == .EEXIST {
            let unique = directory.appending(component: fileName(for: name, collisionSuffix: "-\(UUID())"))
            try publish(stagingFile, to: unique)
            return unique
        }
    }

    private static func publish(_ source: URL, to destination: URL) throws {
        // The replacement directory is on the target volume. An exclusive rename publishes without clobbering.
        let failure = source.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in
                guard let from, let to else { return EINVAL }
                return renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
        if failure != 0 { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
    }

    private static func fileName(for name: String, collisionSuffix: String = "") -> String {
        let stem = name.hasSuffix(archiveExtension) ? name.dropLast(archiveExtension.count) : name[...]
        let suffix = collisionSuffix + archiveExtension
        var remainingBytes = Int(NAME_MAX) - suffix.utf8.count
        let shortened = stem.prefix { character in
            remainingBytes -= String(character).decomposedStringWithCanonicalMapping.utf8.count
            return remainingBytes >= 0
        }
        return (shortened.isEmpty ? "snapshot" : shortened) + suffix
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    var buildNumber: String { infoDictionary?["CFBundleVersion"] as? String ?? "0" }
}
