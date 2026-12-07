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
    func testJournalMigratesAndExcludesItsDirectoryFromBackups() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = AppPaths.legacyJournal(in: directory)
        let entry = SessionJournal.Entry(date: Date(), kind: .sessionStarted, detail: "Shell", latitude: 1, longitude: 2)
        try JSONEncoder().encode([entry]).write(to: legacy)

        let journal = SessionJournal(storageDirectory: directory)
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
    func testClearWaitsForQueuedWritesAndDeletesLegacyCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = SessionJournal(storageDirectory: directory)
        journal.isEnabled = true
        journal.record(.sessionStarted, "Before clear")
        try JSONEncoder().encode(journal.entries).write(to: AppPaths.legacyJournal(in: directory))

        journal.clear()

        XCTAssertNil(journal.clearError)
        XCTAssertTrue(journal.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.journal(in: directory).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.legacyJournal(in: directory).path))
        XCTAssertTrue(SessionJournal(storageDirectory: directory).entries.isEmpty)

        journal.record(.serverStarted, "After clear")
        XCTAssertEqual(SessionJournal(storageDirectory: directory).entries.map(\.detail), ["After clear"])
    }

    @MainActor
    func testClearFailureKeepsJournalEntries() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let journalDirectory = AppPaths.journal(in: directory).deletingLastPathComponent().path
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: journalDirectory)
            try? FileManager.default.removeItem(at: directory)
        }
        let journal = SessionJournal(storageDirectory: directory)
        journal.isEnabled = true
        journal.record(.sessionStarted, "Shell")
        XCTAssertEqual(SessionJournal(storageDirectory: directory).entries, journal.entries)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: journalDirectory)

        journal.clear()

        XCTAssertNotNil(journal.clearError)
        XCTAssertEqual(journal.entries.map(\.detail), ["Shell"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppPaths.journal(in: directory).path))
    }
}
