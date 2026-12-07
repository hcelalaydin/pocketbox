import Foundation

/// Every location the app writes to. Everything stays inside the app container.
nonisolated enum AppPaths {
    static var fileManager: FileManager { .default }

    /// Visible in the Files app under "On My iPhone > Pocketbox".
    static var documents: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Mounted into Linux at /root/projects.
    static var projects: URL { ensure(documents.appending(path: "Projects", directoryHint: .isDirectory)) }

    /// Exported system snapshots (.tar.gz), also visible in Files.
    static var snapshots: URL { ensure(documents.appending(path: "Snapshots", directoryHint: .isDirectory)) }

    static var support: URL {
        ensure(fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Pocketbox", directoryHint: .isDirectory))
    }

    static var roots: URL { ensure(support.appending(path: "roots", directoryHint: .isDirectory)) }
    static var defaultRoot: URL { roots.appending(path: "default", directoryHint: .isDirectory) }
    /// The real files of the Linux filesystem (read-only browsing from the host).
    static var defaultRootData: URL { defaultRoot.appending(path: "data", directoryHint: .isDirectory) }
    static var userRecipes: URL { ensure(support.appending(path: "Recipes", directoryHint: .isDirectory)) }
    static var snippets: URL { support.appending(path: "snippets.json") }
    static var environment: URL { support.appending(path: "environment.json") }

    static var bundledRootArchive: URL? { Bundle.main.url(forResource: "root", withExtension: "tar.gz") }

    static func legacyJournal(in support: URL) -> URL {
        support.appending(path: "session-journal.json")
    }

    static func journal(in support: URL) -> URL {
        support.appending(path: "SessionJournal/session-journal.json")
    }

    static func prepareJournal(in support: URL) throws -> URL {
        let destination = journal(in: support)
        var directory = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var backup = URLResourceValues()
        backup.isExcludedFromBackup = true
        try directory.setResourceValues(backup)

        var legacy = legacyJournal(in: support)
        if fileManager.fileExists(atPath: legacy.path) {
            try legacy.setResourceValues(backup)
            if !fileManager.fileExists(atPath: destination.path) {
                try fileManager.moveItem(at: legacy, to: destination)
            }
        }
        return destination
    }

    @discardableResult
    /// True when `url`, after resolving links and "..", is `root` or inside it.
    /// Linux can create links in ~/projects that point at other app data.
    static func isInside(_ url: URL, root: URL) -> Bool {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        return target == base || target.hasPrefix(base + "/")
    }

    static func ensure(_ url: URL) -> URL {
        if !fileManager.fileExists(atPath: url.path) {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// Total size of a directory tree (allocated bytes). Runs synchronously; call off the main actor.
    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey],
            options: [], errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            let values = try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    static var freeDiskSpace: Int64 {
        let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}
