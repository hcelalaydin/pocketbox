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
                    let temporary = ".pocketbox-\(UUID().uuidString).tmp"
                    let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                    guard fd >= 0 else { throw ContainedFile.posixError() }
                    defer {
                        close(fd)
                        unlinkat(directory, temporary, 0)
                    }
                    try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: bytes)
                    guard fchmod(fd, info.st_mode & 0o777) == 0 else { throw ContainedFile.posixError() }
                    let revision = try Revision(target: target.url, metadata: Metadata(ContainedFile.status(of: fd)), hash: SHA256.hash(data: bytes))

                    // The guest can rename or replace the file while the temporary copy is written.
                    let name = target.url.lastPathComponent
                    var liveInfo = stat()
                    guard (try? ContainedFile(file.url, in: file.root).url) == target.url,
                          fstatat(directory, name, &liveInfo, AT_SYMLINK_NOFOLLOW) == 0,
                          Metadata(liveInfo) == metadata else { throw Failure.changed }
                    guard renameat(directory, temporary, directory, name) == 0 else { throw ContainedFile.posixError() }
                    return Snapshot(bytes: bytes, revision: revision)
                }
            } catch where expected != nil && !verified {
                throw Failure.changed
            }
        }
    }
}
