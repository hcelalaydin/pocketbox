import CryptoKit
import Darwin
import Foundation

nonisolated struct EditorFile: Sendable {
    let url: URL
    let root: URL

    static let maxBytes = 4 * 1024 * 1024
    private static let writer = Writer()

    enum Failure: LocalizedError {
        case tooLarge, notUTF8, changed

        var errorDescription: String? {
            switch self {
            case .tooLarge: "The file is larger than 4 MiB. Open it from the terminal instead."
            case .notUTF8: "This file is not UTF-8 text."
            case .changed: "Changed on disk since you opened it"
            }
        }
    }

    struct Snapshot: Equatable, Sendable {
        let bytes: Data
        fileprivate let revision: Revision

        func hasEdits(_ contents: Data) -> Bool { contents != bytes }
    }

    fileprivate struct Revision: Equatable, Sendable {
        let target: URL
        let metadata: Metadata
        let hash: SHA256.Digest
    }

    fileprivate struct Metadata: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int
        let size: off_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            size = info.st_size
        }
    }

    func load() throws -> Snapshot {
        let snapshot = try withOpenFile { target, _, fd in try Self.read(fd, target: target.url) }
        guard String(validating: snapshot.bytes, as: UTF8.self) != nil else { throw Failure.notUTF8 }
        return snapshot
    }

    func save(_ bytes: Data, basedOn snapshot: Snapshot?) async throws -> Snapshot {
        try await Self.writer.replace(self, bytes: bytes, expected: snapshot?.revision)
    }

    private func withOpenFile<T>(_ body: (ContainedFile, Int32, Int32) throws -> T) throws -> T {
        let target = try ContainedFile(url, in: root)
        let directory = try target.openParentDirectory()
        defer { close(directory) }
        let fd = try target.openRegularFile(in: directory)
        defer { close(fd) }
        return try body(target, directory, fd)
    }

    private static func read(_ fd: Int32, target: URL) throws -> Snapshot {
        let metadata = try Metadata(ContainedFile.status(of: fd))
        guard metadata.size <= maxBytes else { throw Failure.tooLarge }
        // Probe for one extra byte so a file that grows after fstat also hits the limit.
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let bytes = try handle.read(upToCount: maxBytes + 1) ?? Data()
        guard bytes.count <= maxBytes else { throw Failure.tooLarge }
        guard try Metadata(ContainedFile.status(of: fd)) == metadata, metadata.size == bytes.count else {
            throw Failure.changed
        }
        return Snapshot(bytes: bytes, revision: Revision(target: target, metadata: metadata, hash: SHA256.hash(data: bytes)))
    }

    /// Serializes the check and atomic replacement across Pocketbox windows.
    private actor Writer {
        func replace(_ file: EditorFile, bytes: Data, expected: Revision?) throws -> Snapshot {
            guard bytes.count <= maxBytes else { throw Failure.tooLarge }
            var verified = false
            do {
                return try file.withOpenFile { target, directory, currentFD in
                    let info = try ContainedFile.status(of: currentFD)
                    let metadata = Metadata(info)
                    if let expected {
                        guard metadata == expected.metadata, target.url == expected.target,
                              try EditorFile.read(currentFD, target: target.url).revision == expected else {
                            throw Failure.changed
                        }
                    }
                    verified = true
                    return try write(bytes, to: target.url, in: directory, mode: info.st_mode & 0o777) { temporary in
                        try verifyCurrentFile(file, target: target.url, directory: directory, metadata: metadata)
                        guard renameat(directory, temporary, directory, target.url.lastPathComponent) == 0 else {
                            throw ContainedFile.posixError()
                        }
                    }
                }
            } catch let error as POSIXError where !verified {
                if expected == nil && error.code == .ENOENT { return try recreate(file, bytes: bytes) }
                if expected != nil && (error.code == .ENOENT || error.code == .ELOOP) { throw Failure.changed }
                throw error
            } catch FilesDiskError.notRegularFile where expected != nil && !verified {
                throw Failure.changed
            } catch Failure.tooLarge where expected != nil && !verified {
                throw Failure.changed
            }
        }

        private func recreate(_ file: EditorFile, bytes: Data) throws -> Snapshot {
            let name = file.url.lastPathComponent
            guard ContainedFile.isValidName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
            let folder = file.url.deletingLastPathComponent()
            let parent = try ContainedFile(folder, in: file.root)
            let directory = try parent.openDirectory()
            defer { close(directory) }
            return try write(bytes, to: parent.url.appending(component: name), in: directory, mode: 0o644) { temporary in
                let liveParent = try ContainedFile(folder, in: file.root)
                guard liveParent.url == parent.url else { throw Failure.changed }
                let liveDirectory = try liveParent.openDirectory()
                defer { close(liveDirectory) }
                try verifyDirectory(directory, matches: liveDirectory)

                // A dangling symlink or a new entry at this name blocks recreation.
                guard renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL)) == 0 else {
                    throw ContainedFile.posixError()
                }
            }
        }

        private func verifyCurrentFile(_ file: EditorFile, target: URL, directory: Int32, metadata: Metadata) throws {
            // The guest can change the file or its parent while the temporary copy is written.
            do {
                let live = try ContainedFile(file.url, in: file.root)
                guard live.url == target else { throw Failure.changed }
                let liveDirectory = try live.openParentDirectory()
                defer { close(liveDirectory) }
                try verifyDirectory(directory, matches: liveDirectory)
                var info = stat()
                guard fstatat(directory, target.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    throw ContainedFile.posixError()
                }
                guard Metadata(info) == metadata else { throw Failure.changed }
            } catch let error as POSIXError where error.code == .ENOENT || error.code == .ELOOP {
                throw Failure.changed
            }
        }

        private func verifyDirectory(_ directory: Int32, matches liveDirectory: Int32) throws {
            let original = try ContainedFile.status(of: directory)
            let live = try ContainedFile.status(of: liveDirectory)
            guard original.st_dev == live.st_dev, original.st_ino == live.st_ino else { throw Failure.changed }
        }

        private func write(_ bytes: Data, to target: URL, in directory: Int32, mode: mode_t,
                           install: (String) throws -> Void) throws -> Snapshot {
            let temporary = ".pocketbox-\(UUID().uuidString).tmp"
            let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw ContainedFile.posixError() }
            defer {
                close(fd)
                unlinkat(directory, temporary, 0)
            }
            try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: bytes)
            guard fchmod(fd, mode) == 0 else { throw ContainedFile.posixError() }
            let revision = try Revision(target: target, metadata: Metadata(ContainedFile.status(of: fd)), hash: SHA256.hash(data: bytes))
            try install(temporary)
            return Snapshot(bytes: bytes, revision: revision)
        }
    }
}
