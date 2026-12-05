import Darwin
import Foundation

/// File operations for /run/pocketbox, a host folder that Linux can write to.
///
/// Linux can put anything there, including symbolic links (realfs creates real
/// host links) that point at other Pocketbox data. The app reads, writes and
/// deletes in that folder with its own permissions, so it never follows a link
/// there and only touches regular files in real directories it owns.
nonisolated enum BridgeFiles {
    /// Largest request the app reads. Real requests are a few hundred bytes.
    static let maxRequestBytes = 64 * 1024

    /// Makes sure `url` is a real directory, not a link or a file. Anything else
    /// in its place (put there by Linux) is removed first; a link is removed
    /// itself, never its target.
    @discardableResult
    static func ensureRealDirectory(_ url: URL) -> Bool {
        let path = url.path
        var info = stat()
        if lstat(path, &info) == 0 {
            if (info.st_mode & S_IFMT) == S_IFDIR { return true }
            unlink(path) // a link or a file
        }
        if mkdir(path, 0o755) != 0 && errno != EEXIST { return false }
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    /// Removes the regular files and links directly inside `url` (links
    /// themselves, never their targets). Subdirectories are left alone.
    static func clearDirectory(_ url: URL) {
        guard ensureRealDirectory(url),
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return }
        for name in names {
            let path = url.appending(path: name).path
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            if (info.st_mode & S_IFMT) != S_IFDIR { unlink(path) }
        }
    }

    /// Reads a regular file without following links, up to `limit` bytes.
    /// Returns nil for links, directories, devices, FIFOs and larger files.
    static func readRegularFile(_ url: URL, limit: Int = maxRequestBytes) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= off_t(limit) else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count >= 0 else { return nil }
        return data.prefix(count)
    }

    /// Writes `data` as `name` in the real directory `dir`: a new temporary file
    /// (never an existing one or a link), then rename, which replaces whatever
    /// entry has that name without following it.
    @discardableResult
    static func writeAtomically(_ data: Data, to dir: URL, name: String) -> Bool {
        guard ensureRealDirectory(dir) else { return false }
        let tmp = dir.appending(path: ".\(name).\(UUID().uuidString).tmp").path
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return false }
        let ok = data.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
        close(fd)
        guard ok, rename(tmp, dir.appending(path: name).path) == 0 else {
            unlink(tmp)
            return false
        }
        return true
    }

    /// Request ids come from file names Linux chooses: keep them to a safe set.
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 100 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
    }
}
