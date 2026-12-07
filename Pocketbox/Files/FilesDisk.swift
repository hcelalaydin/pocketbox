import Darwin
import Foundation

nonisolated enum FilesDiskError: LocalizedError {
    case outsideRoot, notDirectory, notRegularFile

    var errorDescription: String? {
        switch self {
        case .outsideRoot: "This path points outside the selected location."
        case .notDirectory: "This item is no longer a folder."
        case .notRegularFile: "This item is not a regular file."
        }
    }
}

/// Resolve live links for each action, then use directory-relative opens for file I/O.
nonisolated struct ContainedFile: Sendable {
    let url: URL
    private let root: URL

    init(_ url: URL, in root: URL) throws {
        let parent = try Self.realPath(root.deletingLastPathComponent())
        let base = URL(fileURLWithPath: parent, isDirectory: true)
            .appending(component: root.lastPathComponent, directoryHint: .isDirectory)
        var info = stat()
        guard lstat(base.path, &info) == 0 else { throw Self.posixError() }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { throw FilesDiskError.outsideRoot }

        let path = try Self.realPath(url)
        let rootPath = base.path
        guard path.utf8.elementsEqual(rootPath.utf8) || path.utf8.starts(with: (rootPath + "/").utf8) else {
            throw FilesDiskError.outsideRoot
        }
        self.url = URL(fileURLWithPath: path, isDirectory: false)
        self.root = base
    }

    private static func realPath(_ url: URL) throws -> String {
        guard let resolved = realpath(url.path, nil) else { throw posixError() }
        defer { free(resolved) }
        guard let path = String(validatingCString: resolved) else { throw CocoaError(.fileReadInvalidFileName) }
        return path
    }

    func openDirectory() throws -> Int32 {
        try openDirectory(at: url)
    }

    func renameEntry(_ name: String, to newName: String) throws {
        guard Self.isValidName(name), Self.isValidName(newName) else { throw CocoaError(.fileWriteInvalidFileName) }
        let directory = try openDirectory()
        defer { close(directory) }
        guard renameatx_np(directory, name, directory, newName, UInt32(RENAME_EXCL)) == 0 else {
            throw Self.posixError()
        }
    }

    func deleteEntry(_ name: String) throws {
        guard Self.isValidName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let directory = try openDirectory()
        defer { close(directory) }
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.posixError() }
        if (info.st_mode & S_IFMT) == S_IFDIR {
            try FileManager.default.removeItem(at: url.appending(component: name))
        } else {
            guard unlinkat(directory, name, 0) == 0 else { throw Self.posixError() }
        }
    }

    func openParentDirectory() throws -> Int32 {
        guard url.path != root.path else { throw FilesDiskError.notRegularFile }
        return try openDirectory(at: url.deletingLastPathComponent())
    }

    func openRegularFile(in directory: Int32) throws -> Int32 {
        let fd = openat(directory, url.lastPathComponent, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Self.posixError() }
        do {
            guard (try Self.status(of: fd).st_mode & S_IFMT) == S_IFREG else { throw FilesDiskError.notRegularFile }
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    private func openDirectory(at directory: URL) throws -> Int32 {
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var fd = open(root.path, flags)
        guard fd >= 0 else { throw Self.posixError() }
        let relativePath = directory.path.utf8.dropFirst(root.path.utf8.count).split(separator: UInt8(ascii: "/"))
        for component in relativePath {
            let child = openat(fd, String(decoding: component, as: UTF8.self), flags)
            let error = child < 0 ? Self.posixError() : nil
            close(fd)
            if let error { throw error }
            fd = child
        }
        return fd
    }

    static func status(of fd: Int32) throws -> stat {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw posixError() }
        return info
    }

    static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains { $0 == 0 || $0 == UInt8(ascii: "/") }
    }
}

/// A temporary file kept alive until Quick Look or the share sheet dismisses.
nonisolated final class PreparedFile: Sendable {
    let url: URL

    fileprivate init(url: URL) { self.url = url }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

nonisolated enum FilesTransfer {
    static func prepare(_ source: URL, in root: URL, zip: Bool = false) throws -> PreparedFile {
        let file = try ContainedFile(source, in: root)
        let temporary = try temporaryDirectory()
        let target = temporary.appending(component: source.lastPathComponent + (zip ? ".zip" : ""))
        do {
            if zip {
                let fd = try file.openDirectory()
                defer { close(fd) }
                let folder = URL(fileURLWithPath: file.url.path, isDirectory: true)
                try coordinatedRead(folder, options: .forUploading) { archive in
                    let liveFD = try ContainedFile(source, in: root).openDirectory()
                    defer { close(liveFD) }
                    let original = try ContainedFile.status(of: fd)
                    let current = try ContainedFile.status(of: liveFD)
                    guard original.st_ino == current.st_ino, original.st_dev == current.st_dev else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    try FileManager.default.copyItem(at: archive, to: target)
                }
            } else {
                let directory = try file.openParentDirectory()
                defer { close(directory) }
                let fd = try file.openRegularFile(in: directory)
                defer { close(fd) }
                let targetFD = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                guard targetFD >= 0 else { throw ContainedFile.posixError() }
                defer { close(targetFD) }
                guard fcopyfile(fd, targetFD, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
                    throw ContainedFile.posixError()
                }
            }
            return PreparedFile(url: target)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    static func importItem(_ source: URL, into folder: URL, in root: URL) throws {
        guard source.isFileURL, ContainedFile.isValidName(source.lastPathComponent) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try coordinatedRead(source) { item in
            try copy(item, named: source.lastPathComponent, into: folder, in: root)
        }
    }

    static func duplicate(_ source: URL, in root: URL) throws {
        _ = try ContainedFile(source, in: root)
        let folder = source.deletingLastPathComponent()
        let directory = try ContainedFile(folder, in: root).url
        try copy(directory.appending(component: source.lastPathComponent), named: source.lastPathComponent, into: folder, in: root)
    }

    private static func copy(_ source: URL, named name: String, into folder: URL, in root: URL) throws {
        let temporary = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporary) }
        let staged = temporary.appending(component: name)
        try FileManager.default.copyItem(at: source, to: staged)

        // The copy may take a while. Check the destination before installing it.
        let directory = try ContainedFile(folder, in: root).openDirectory()
        defer { close(directory) }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        for index in 1...999 {
            let candidate = index == 1 ? name : "\(base) \(index)" + (ext.isEmpty ? "" : ".\(ext)")
            if renameatx_np(AT_FDCWD, staged.path, directory, candidate, UInt32(RENAME_EXCL)) == 0 { return }
            let error = ContainedFile.posixError()
            if error.code != .EEXIST { throw error }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    private static func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    private static func coordinatedRead(_ url: URL, options: NSFileCoordinator.ReadingOptions = [],
                                        read: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: options, error: &coordinationError) { item in
            result = Result { try read(item) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        try result.get()
    }
}

nonisolated enum ArchiveExtraction {
    static func command(for name: String, replacing: Bool) -> String {
        let archive = Formatting.shellQuote("./" + name)
        if (name as NSString).pathExtension.lowercased() == "zip" {
            return "unzip \(replacing ? "-o" : "-n") \(archive)"
        }
        return "tar \(replacing ? "-xf" : "-xkf") \(archive)"
    }
}
