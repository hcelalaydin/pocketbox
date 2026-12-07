import Foundation
import XCTest
@testable import Pocketbox

final class RuntimeTests: XCTestCase {
    func testSnapshotImportFromSavedLocationKeepsBothCopies() throws {
        try withTemporaryDirectory { directory in
            let source = directory.appending(path: "example.tar.gz")
            let contents = Data("original snapshot".utf8)
            try contents.write(to: source)

            let imported = try SnapshotArchive.importFile(source, to: directory)

            XCTAssertNotEqual(imported, source)
            XCTAssertTrue(imported.lastPathComponent.hasSuffix(".tar.gz"))
            XCTAssertEqual(try Data(contentsOf: source), contents)
            XCTAssertEqual(try Data(contentsOf: imported), contents)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                           [source.lastPathComponent, imported.lastPathComponent])
        }
    }

    func testFailedSnapshotWriteRemovesPartialFileAndKeepsExistingBackup() throws {
        try withTemporaryDirectory { directory in
            let existing = directory.appending(path: "example.tar.gz")
            let contents = Data("existing snapshot".utf8)
            try contents.write(to: existing)
            var stagedDirectory: URL?

            XCTAssertThrowsError(try SnapshotArchive.writeSnapshot(named: existing.lastPathComponent, to: directory) { staging in
                stagedDirectory = staging.deletingLastPathComponent()
                try Data("partial export".utf8).write(to: staging)
                throw CocoaError(.fileWriteOutOfSpace)
            })

            XCTAssertEqual(try Data(contentsOf: existing), contents)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [existing.lastPathComponent])
            let removed = try XCTUnwrap(stagedDirectory)
            XCTAssertFalse(FileManager.default.fileExists(atPath: removed.path))
        }
    }

    func testSimultaneousSnapshotWritesWithSameNameKeepBothArchives() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = Data("first snapshot".utf8)
        let second = Data("second snapshot".utf8)
        let name = "example.tar.gz"

        async let firstURL = SnapshotArchive.writeSnapshot(named: name, to: directory) { try first.write(to: $0) }
        async let secondURL = SnapshotArchive.writeSnapshot(named: name, to: directory) { try second.write(to: $0) }
        let (firstFile, secondFile) = try await (firstURL, secondURL)

        XCTAssertNotEqual(firstFile, secondFile)
        XCTAssertEqual(try Data(contentsOf: firstFile), first)
        XCTAssertEqual(try Data(contentsOf: secondFile), second)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                       [firstFile.lastPathComponent, secondFile.lastPathComponent])
    }

    func testRootImportWithoutInitKeepsPreviousRoot() throws {
        try withTemporaryDirectory { directory in
            let root = directory.appending(path: "default")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let oldFile = root.appending(path: "keep")
            let contents = Data("previous system".utf8)
            try contents.write(to: oldFile)
            let archive = directory.appending(path: "empty.tar")
            // A valid empty tar consists of two 512-byte end-of-archive records.
            try Data(count: 1024).write(to: archive)

            XCTAssertThrowsError(try PBRuntime.shared().importRootArchive(archive, toDirectory: root, progress: nil)) {
                XCTAssertTrue($0.localizedDescription.contains("/sbin/init"))
            }

            XCTAssertEqual(try Data(contentsOf: oldFile), contents)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                           [root.lastPathComponent, archive.lastPathComponent])
        }
    }

    func testRecoveryRestoresLegacyPreviousRootAndRemovesAbandonedImport() throws {
        try withTemporaryDirectory { directory in
            let root = directory.appending(path: "default")
            let previous = directory.appending(path: ".previous-\(UUID())")
            let staging = directory.appending(path: ".import-\(UUID())")
            let oldContents = Data("previous system".utf8)
            try createRootLayout(at: previous, metadata: oldContents)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)

            try PBRuntime.shared().recoverRootDirectory(root)

            XCTAssertEqual(try Data(contentsOf: root.appending(path: "meta.db")), oldContents)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [root.lastPathComponent])
        }
    }

    func testRecoveryRollsBackPublishedRootBeforeBootWasConfirmed() throws {
        try withTemporaryDirectory { directory in
            let root = directory.appending(path: "default")
            let transaction = UUID().uuidString
            let oldContents = Data("previous system".utf8)
            try createRootLayout(at: directory.appending(path: ".previous-\(transaction)"), metadata: oldContents)
            try createRootLayout(at: root, metadata: Data("new system".utf8))
            try transaction.write(to: directory.appending(path: ".swap-default"), atomically: true, encoding: .utf8)

            try PBRuntime.shared().recoverRootDirectory(root)
            try PBRuntime.shared().recoverRootDirectory(root)

            XCTAssertEqual(try Data(contentsOf: root.appending(path: "meta.db")), oldContents)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [root.lastPathComponent])
        }
    }

    func testSpawnRejectsOversizedUTF8EnvironmentBeforeStartingProcess() {
        let variable = "VAR=" + String(repeating: "🙂", count: 4096)

        XCTAssertThrowsError(try PBRuntime.shared().spawn(["/bin/sh"], environment: [variable], columns: 80, rows: 25)) {
            XCTAssertTrue($0.localizedDescription.contains("16384-byte limit"))
        }
    }

    func testSpawnRejectsEmbeddedNullBeforeStartingProcess() {
        XCTAssertThrowsError(try PBRuntime.shared().spawn(["/bin/sh"], environment: ["VAR=before\u{0}after"], columns: 80, rows: 25)) {
            XCTAssertTrue($0.localizedDescription.contains("invalid text"))
        }
    }

    @MainActor
    func testProcessTreeIncludesOrphansAndCyclesOnce() {
        typealias Row = ProcessListView.Row
        let links = [(3, 2), (9, 8), (7, 99), (2, 1), (1, 0), (8, 9), (10, 10), (3, 2)]
        let samples = links.map { pid, parent in
            Row(pid: pid, parent: parent, name: "process", zombie: false, depth: 0)
        }

        let rows = Row.organized(samples)

        XCTAssertEqual(rows.map(\.pid), [1, 2, 3, 7, 8, 9, 10])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 0, 0, 1, 0])
    }

    @MainActor
    func testZeroAvailableMemoryShowsLowMemoryAndFullGauge() {
        let memory = MemorySample(footprint: 100, available: 0)

        XCTAssertTrue(memory.isLow)
        XCTAssertEqual(memory.usageFraction(physicalMemory: 400), 1)
    }

    @MainActor
    func testUnsupportedMemoryMeasurementUsesPhysicalMemory() {
        let memory = MemorySample(footprint: 100, available: nil)

        XCTAssertFalse(memory.isLow)
        XCTAssertEqual(memory.usageFraction(physicalMemory: 400), 0.25)
    }

    private func createRootLayout(at root: URL, metadata: Data) throws {
        try FileManager.default.createDirectory(at: root.appending(path: "data"), withIntermediateDirectories: true)
        try metadata.write(to: root.appending(path: "meta.db"))
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "runtime-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}
