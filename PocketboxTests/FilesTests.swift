import Darwin
import Foundation
import XCTest
@testable import Pocketbox

final class FilesTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testRegularFileReplacedByLinkIsRejected() async throws {
        let root = try temporaryRoot()
        let outside = try temporaryRoot().appending(component: "private.txt")
        try Data("private".utf8).write(to: outside)
        let url = root.appending(component: "notes.txt")
        try Data("notes".utf8).write(to: url)
        let file = EditorFile(url: url, root: root)
        let snapshot = try file.load()
        XCTAssertEqual(snapshot.bytes, Data("notes".utf8))

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: outside)
        XCTAssertThrowsError(try file.load()) { error in
            guard case FilesDiskError.outsideRoot = error else { return XCTFail("Unexpected error \(error)") }
        }
        XCTAssertThrowsError(try FilesTransfer.prepare(url, in: root))
        do {
            _ = try await file.save(Data("draft".utf8), basedOn: snapshot)
            XCTFail("Expected an outside-root error")
        } catch FilesDiskError.outsideRoot {}
        XCTAssertEqual(try Data(contentsOf: outside), Data("private".utf8))
    }

    func testInsideLinkAndLinkedParentAreCheckedAtOpen() throws {
        let root = try temporaryRoot()
        let folder = root.appending(component: "folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let url = folder.appending(component: "notes.txt")
        try Data("notes".utf8).write(to: url)
        let link = root.appending(component: "alias.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertEqual(try EditorFile(url: link, root: root).load().bytes, Data("notes".utf8))

        let checked = try ContainedFile(link, in: root)
        let outside = try temporaryRoot()
        try FileManager.default.moveItem(at: folder, to: outside.appending(component: "folder"))
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside.appending(component: "folder"))
        XCTAssertThrowsError(try ContainedFile(link, in: root))
        XCTAssertThrowsError(try checked.openParentDirectory())
    }

    func testRootCannotBeReplacedWithLink() throws {
        let container = try temporaryRoot()
        let outside = try temporaryRoot()
        try Data().write(to: outside.appending(component: "notes.txt"))
        let root = container.appending(component: "Projects", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: outside)
        XCTAssertThrowsError(try EditorFile(url: root.appending(component: "notes.txt"), root: root).load())
    }

    func testEditorReadLimitAndUTF8Validation() throws {
        let root = try temporaryRoot()
        let url = root.appending(component: "notes.txt")
        let file = EditorFile(url: url, root: root)
        try Data(repeating: 0x41, count: EditorFile.maxBytes).write(to: url)
        XCTAssertEqual(try file.load().bytes.count, EditorFile.maxBytes)

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 1 << 30)
        XCTAssertThrowsError(try file.load()) { error in
            guard case EditorFile.Failure.tooLarge = error else { return XCTFail("Unexpected error \(error)") }
        }
        try Data([0xff]).write(to: url)
        XCTAssertThrowsError(try file.load()) { error in
            guard case EditorFile.Failure.notUTF8 = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testDirtyComparesUTF8Bytes() throws {
        let root = try temporaryRoot()
        let url = root.appending(component: "notes.txt")
        let decomposed = "e\u{301}"
        let composed = "\u{e9}"
        XCTAssertEqual(decomposed, composed)
        try Data(decomposed.utf8).write(to: url)
        let snapshot = try EditorFile(url: url, root: root).load()
        XCTAssertFalse(snapshot.hasEdits(Data(decomposed.utf8)))
        XCTAssertTrue(snapshot.hasEdits(Data(composed.utf8)))
    }

    func testSaveDetectsContentChangedWithSameSizeAndModificationTime() async throws {
        let root = try temporaryRoot()
        let url = root.appending(component: "notes.txt")
        let file = EditorFile(url: url, root: root)
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        try Data("old".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
        let snapshot = try file.load()

        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data("new".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
        do {
            _ = try await file.save(Data("mine".utf8), basedOn: snapshot)
            XCTFail("Expected a conflict")
        } catch EditorFile.Failure.changed {}
        XCTAssertEqual(try file.load().bytes, Data("new".utf8))

        let overwritten = try await file.save(Data("mine".utf8), basedOn: nil)
        XCTAssertEqual(try file.load().bytes, overwritten.bytes)
        _ = try await file.save(Data("mine again".utf8), basedOn: overwritten)
        XCTAssertEqual(try file.load().bytes, Data("mine again".utf8))
    }

    func testStaleEditorCannotOverwriteAnotherSaveOrRecreateMovedFile() async throws {
        let root = try temporaryRoot()
        let url = root.appending(component: "notes.txt")
        let file = EditorFile(url: url, root: root)
        try Data("first".utf8).write(to: url)
        let first = try file.load()
        let second = try file.load()
        let saved = try await file.save(Data("updated".utf8), basedOn: first)
        do {
            _ = try await file.save(Data("stale".utf8), basedOn: second)
            XCTFail("Expected an editor conflict")
        } catch EditorFile.Failure.changed {}
        XCTAssertEqual(try file.load().bytes, saved.bytes)

        let moved = root.appending(component: "moved.txt")
        try FileManager.default.moveItem(at: url, to: moved)
        do {
            _ = try await file.save(Data("stale".utf8), basedOn: saved)
            XCTFail("Expected a conflict for the old path")
        } catch EditorFile.Failure.changed {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: moved), saved.bytes)

        // The same bytes and mtime at the old path still belong to a new file.
        let attributes = try FileManager.default.attributesOfItem(atPath: moved.path)
        let time = try XCTUnwrap(attributes[.modificationDate] as? Date)
        try saved.bytes.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
        do {
            _ = try await file.save(Data("stale".utf8), basedOn: saved)
            XCTFail("Expected a conflict for the replacement inode")
        } catch EditorFile.Failure.changed {}
    }

    func testOverwriteRecreatesMovedAndDeletedFile() async throws {
        let root = try temporaryRoot()
        let folder = root.appending(component: "folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let url = folder.appending(component: "notes.txt")
        let moved = folder.appending(component: "moved.txt")
        let original = Data("original".utf8)
        try original.write(to: url)
        let file = EditorFile(url: url, root: root)
        try FileManager.default.moveItem(at: url, to: moved)

        let firstDraft = Data("first draft".utf8)
        let recreated = try await file.save(firstDraft, basedOn: nil)
        XCTAssertEqual(recreated.bytes, firstDraft)
        XCTAssertEqual(try file.load(), recreated)
        XCTAssertEqual(try Data(contentsOf: moved), original)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o644)

        try FileManager.default.removeItem(at: url)
        let secondDraft = Data("second draft".utf8)
        let restored = try await file.save(secondDraft, basedOn: nil)
        XCTAssertEqual(restored.bytes, secondDraft)
        XCTAssertEqual(try file.load(), restored)
    }

    func testOverwriteLeavesDanglingSymlinkInPlace() async throws {
        let root = try temporaryRoot()
        let url = root.appending(component: "notes.txt")
        let missing = root.appending(component: "missing.txt")
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: missing)
        do {
            _ = try await EditorFile(url: url, root: root).save(Data("draft".utf8), basedOn: nil)
            XCTFail("Expected the existing link to block recreation")
        } catch let error as POSIXError where error.code == .EEXIST {}
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: url.path), missing.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["notes.txt"])
    }

    func testOverwriteRejectsMissingFileInExternalFolder() async throws {
        let root = try temporaryRoot()
        let outside = try temporaryRoot()
        let folder = root.appending(component: "folder", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside)
        let url = folder.appending(component: "notes.txt")
        do {
            _ = try await EditorFile(url: url, root: root).save(Data("draft".utf8), basedOn: nil)
            XCTFail("Expected an outside-root error for the parent folder")
        } catch FilesDiskError.outsideRoot {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    func testSaveReportsPermissionError() async throws {
        try XCTSkipIf(geteuid() == 0, "Root bypasses file permissions")
        let root = try temporaryRoot()
        let url = root.appending(component: "notes.txt")
        try Data("original".utf8).write(to: url)
        let file = EditorFile(url: url, root: root)
        let snapshot = try file.load()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)

        do {
            _ = try await file.save(Data("draft".utf8), basedOn: snapshot)
            XCTFail("Expected a permission error")
        } catch let error as POSIXError where error.code == .EACCES {}
    }

    func testRenameAndDeleteOperateOnBrokenAndExternalLinks() throws {
        let root = try temporaryRoot()
        let outside = try temporaryRoot()
        let privateFile = outside.appending(component: "private.txt")
        let original = Data("private".utf8)
        try original.write(to: privateFile)
        let folder = try ContainedFile(root, in: root)
        let link = root.appending(component: "link")
        let renamed = root.appending(component: "renamed")

        for destination in [root.appending(component: "missing"), outside] {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
            try folder.renameEntry("link", to: "renamed")
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: renamed.path), destination.path)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["renamed"])
            try folder.deleteEntry("renamed")
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        }
        XCTAssertEqual(try Data(contentsOf: privateFile), original)
    }

    func testDeleteEntryRemovesNonemptyDirectory() throws {
        let root = try temporaryRoot()
        let folder = root.appending(component: "folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: folder.appending(component: "file"))
        try ContainedFile(root, in: root).deleteEntry("folder")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testPreparedFilesUseIndependentDirectoriesAndCleanUp() throws {
        let root = try temporaryRoot()
        let source = root.appending(component: "notes.txt")
        try Data("first".utf8).write(to: source)
        var first: PreparedFile? = try FilesTransfer.prepare(source, in: root)
        let firstURL = try XCTUnwrap(first?.url)
        try Data("second".utf8).write(to: source)
        let second = try FilesTransfer.prepare(source, in: root)
        XCTAssertNotEqual(firstURL.deletingLastPathComponent(), second.url.deletingLastPathComponent())
        XCTAssertEqual(try Data(contentsOf: firstURL), Data("first".utf8))
        first = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstURL.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: second.url), Data("second".utf8))
    }

    func testDuplicateUsesAnAvailableName() throws {
        let root = try temporaryRoot()
        let source = root.appending(component: "notes.txt")
        let existing = root.appending(component: "notes 2.txt")
        try Data("source".utf8).write(to: source)
        try Data("existing".utf8).write(to: existing)
        try FilesTransfer.duplicate(source, in: root)
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appending(component: "notes 3.txt")), Data("source".utf8))
    }

    func testNamesRejectPathSeparatorsEvenWithCombiningMarks() {
        XCTAssertFalse(ContainedFile.isValidName("../\u{301}name.txt"))
        XCTAssertFalse(ContainedFile.isValidName("name\0.txt"))
        XCTAssertTrue(ContainedFile.isValidName("\u{301}name.txt"))
    }

    func testArchiveExtractionKeepAndReplaceCommands() {
        XCTAssertEqual(ArchiveExtraction.command(for: "backup.zip", replacing: false), "unzip -n ./backup.zip")
        XCTAssertEqual(ArchiveExtraction.command(for: "backup.tar.gz", replacing: false), "tar -xkf ./backup.tar.gz")
        XCTAssertEqual(ArchiveExtraction.command(for: "backup.tar.gz", replacing: true), "tar -xf ./backup.tar.gz")
        XCTAssertEqual(ArchiveExtraction.command(for: "-it's new.ZIP", replacing: true), "unzip -o './-it'\\''s new.ZIP'")
    }
}
