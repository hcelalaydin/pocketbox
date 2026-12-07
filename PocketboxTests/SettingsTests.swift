import UserNotifications
import XCTest
@testable import Pocketbox

final class SettingsTests: XCTestCase {
    private typealias Variable = EnvironmentSettings.Variable

    @MainActor
    func testConvertingPlainVariableToSecretPreservesItsValue() throws {
        let original = Variable(name: "TOKEN", value: "original value", isSecret: false)
        var draft = original
        draft.isSecret = true

        let edit = try EnvironmentSettings.prepare(draft, in: [original], storedSecret: nil)

        XCTAssertEqual(edit.variable.id, original.id)
        XCTAssertTrue(edit.variable.isSecret)
        XCTAssertTrue(edit.variable.value.isEmpty)
        XCTAssertEqual(edit.secret, original.value)
    }

    @MainActor
    func testConvertingSecretToPlainUsesSavedKeychainValue() throws {
        let original = Variable(name: "TOKEN", value: "", isSecret: true)
        var draft = original
        draft.isSecret = false

        let edit = try EnvironmentSettings.prepare(draft, in: [original], storedSecret: "saved value")

        XCTAssertEqual(edit.variable.id, original.id)
        XCTAssertFalse(edit.variable.isSecret)
        XCTAssertEqual(edit.variable.value, "saved value")
        XCTAssertNil(edit.secret)
    }

    @MainActor
    func testExistingSecretCanBeKeptOrReplaced() throws {
        let original = Variable(name: "TOKEN", value: "", isSecret: true)
        let unchanged = try EnvironmentSettings.prepare(original, in: [original], storedSecret: "old")
        var draft = original
        draft.value = "new"
        let replacement = try EnvironmentSettings.prepare(draft, in: [original], storedSecret: "old")

        XCTAssertEqual(unchanged.secret, "old")
        XCTAssertEqual(replacement.secret, "new")
        XCTAssertEqual(replacement.variable, original)
    }

    @MainActor
    func testEmptySecretRequiresAValueWhenThereIsNoSavedSecret() {
        let draft = Variable(name: "TOKEN", value: "", isSecret: true)
        XCTAssertEqual(EnvironmentSettings.validationError(for: draft, in: [], hasStoredSecret: false), .missingSecret)
        XCTAssertThrowsError(try EnvironmentSettings.prepare(draft, in: [], storedSecret: "orphan")) { error in
            XCTAssertEqual(error as? EnvironmentSettings.EditError, .missingSecret)
        }
        XCTAssertThrowsError(try EnvironmentSettings.prepare(draft, in: [draft], storedSecret: nil)) { error in
            XCTAssertEqual(error as? EnvironmentSettings.EditError, .missingSecret)
        }
    }

    @MainActor
    func testNamesMustBeUniqueAcrossPlainAndSecretVariables() throws {
        let original = Variable(name: "TOKEN", value: "original", isSecret: false)
        let duplicate = Variable(name: "TOKEN", value: "new", isSecret: true)
        XCTAssertThrowsError(try EnvironmentSettings.prepare(duplicate, in: [original], storedSecret: nil)) { error in
            XCTAssertEqual(error as? EnvironmentSettings.EditError, .duplicateName)
        }
        XCTAssertNoThrow(try EnvironmentSettings.prepare(original, in: [original], storedSecret: nil))
    }

    @MainActor
    func testNotificationPermissionDistinguishesDeliveryFromNoPermission() {
        XCTAssertTrue(Notifier.allowsDelivery(.authorized))
        XCTAssertTrue(Notifier.allowsDelivery(.provisional))
        XCTAssertTrue(Notifier.allowsDelivery(.ephemeral))
        XCTAssertFalse(Notifier.allowsDelivery(.notDetermined))
        XCTAssertFalse(Notifier.allowsDelivery(.denied))
    }

    func testOnlyLiveNonInitGuestProcessesCountAsWork() {
        XCTAssertFalse(KeepAliveManager.isGuestWork(pid: 1, zombie: false))
        XCTAssertFalse(KeepAliveManager.isGuestWork(pid: 12, zombie: true))
        XCTAssertTrue(KeepAliveManager.isGuestWork(pid: 12, zombie: false))
    }

    @MainActor
    func testJournalMigratesAndExcludesItsDirectoryFromBackups() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = AppPaths.legacyJournal(in: directory)
        let entry = SessionJournal.Entry(date: Date(), kind: .sessionStarted, detail: "Shell", latitude: 1, longitude: 2)
        try JSONEncoder().encode([entry]).write(to: legacy)

        let journal = SessionJournal(storageDirectory: directory)
        await journal.waitUntilLoaded()
        let file = AppPaths.journal(in: directory)

        XCTAssertEqual(journal.entries, [entry])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        #if os(iOS) && !targetEnvironment(simulator)
        let values = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        #endif
    }

    @MainActor
    func testRecordingBeforeJournalLoadsKeepsNewAndPersistedHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try AppPaths.prepareJournal(in: directory)
        let stored = (0..<2_000).map { index in
            SessionJournal.Entry(date: Date(), kind: .sessionStarted, detail: "Shell \(index)")
        }
        try JSONEncoder().encode(stored).write(to: file)

        let journal = SessionJournal(storageDirectory: directory)
        journal.isEnabled = true
        XCTAssertTrue(journal.isLoading)
        journal.record(.serverStarted, "Started before loading finished")
        await journal.waitUntilLoaded()

        XCTAssertEqual(journal.entries.first?.detail, "Started before loading finished")
        XCTAssertEqual(journal.entries.dropFirst(), stored.dropLast())
        let reloaded = SessionJournal(storageDirectory: directory)
        await reloaded.waitUntilLoaded()
        XCTAssertEqual(reloaded.entries, journal.entries)
    }

    @MainActor
    func testClearDuringInitialLoadDeletesSavedHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = AppPaths.legacyJournal(in: directory)
        let entry = SessionJournal.Entry(date: Date(), kind: .sessionStarted, detail: "Saved shell")
        try JSONEncoder().encode([entry]).write(to: legacy)

        let journal = SessionJournal(storageDirectory: directory)
        try await journal.clear()

        XCTAssertFalse(journal.isLoading)
        XCTAssertTrue(journal.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.journal(in: directory).path))
    }

    @MainActor
    func testClearWaitsForQueuedWritesAndDeletesLegacyCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = SessionJournal(storageDirectory: directory)
        await journal.waitUntilLoaded()
        try Data("[]".utf8).write(to: AppPaths.journal(in: directory))
        journal.isEnabled = true
        journal.record(.sessionStarted, "Before clear")
        try JSONEncoder().encode(journal.entries).write(to: AppPaths.legacyJournal(in: directory))

        try await journal.clear()

        XCTAssertTrue(journal.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.journal(in: directory).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.legacyJournal(in: directory).path))
        let cleared = SessionJournal(storageDirectory: directory)
        await cleared.waitUntilLoaded()
        XCTAssertTrue(cleared.entries.isEmpty)

        journal.record(.serverStarted, "After clear")
        let reloaded = SessionJournal(storageDirectory: directory)
        await reloaded.waitUntilLoaded()
        XCTAssertEqual(reloaded.entries.map(\.detail), ["After clear"])
    }

    @MainActor
    func testClearFailureKeepsJournalEntriesAndAllowsRetry() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let journalDirectory = AppPaths.journal(in: directory).deletingLastPathComponent().path
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journalDirectory)
            try? FileManager.default.removeItem(at: directory)
        }
        let journal = SessionJournal(storageDirectory: directory)
        await journal.waitUntilLoaded()
        journal.isEnabled = true
        journal.record(.sessionStarted, "Shell")
        let reloaded = SessionJournal(storageDirectory: directory)
        await reloaded.waitUntilLoaded()
        XCTAssertEqual(reloaded.entries, journal.entries)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: journalDirectory)

        do {
            try await journal.clear()
            XCTFail("Expected clearing a read-only journal directory to throw")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteNoPermission)
        }

        XCTAssertEqual(journal.entries.map(\.detail), ["Shell"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppPaths.journal(in: directory).path))

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journalDirectory)
        try await journal.clear()
        XCTAssertTrue(journal.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.journal(in: directory).path))
    }
}
