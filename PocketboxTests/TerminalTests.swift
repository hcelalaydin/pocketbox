import Foundation
import SwiftTerm
import XCTest
@testable import Pocketbox

final class TerminalTests: XCTestCase {
    func testCANEndsOSCImmediately() {
        var scanner = TerminalStreamScanner()
        let title = "\u{1b}]0;unfinished title"
        XCTAssertTrue(scanner.scan(title.utf8).output.isEmpty)

        let cancelled = scanner.scan("\u{18}visible".utf8)
        XCTAssertEqual(cancelled.output, Array((title + "\u{18}visible").utf8))
        XCTAssertTrue(cancelled.events.isEmpty)

        let next = "\u{1b}[32mgreen"
        XCTAssertEqual(scanner.scan(next.utf8).output, Array(next.utf8))
    }

    func testSUBCancelsOSCWithPendingEscapeAndKeepsNextSequence() {
        var scanner = TerminalStreamScanner()
        let unfinished = "\u{1b}]6464;open;https://example.com"
        XCTAssertTrue(scanner.scan((unfinished + "\u{1b}").utf8).output.isEmpty)

        let next = "\u{1b}]133;A\u{07}ready"
        let result = scanner.scan(("\u{1a}" + next).utf8)
        XCTAssertEqual(result.output, Array((unfinished + "\u{1a}" + next).utf8))
        XCTAssertEqual(result.events, [.promptStart])
    }

    func testEscapeAfterUnterminatedOSCIsForwardedOnce() {
        var scanner = TerminalStreamScanner()
        let prefix = "\u{1b}]0;title\u{1b}"
        let suffix = "[31mtext"
        XCTAssertTrue(scanner.scan(prefix.utf8).output.isEmpty)
        XCTAssertEqual(scanner.scan(suffix.utf8).output, Array((prefix + suffix).utf8))
    }

    func testProgressRemovalFollowsReportsBeforeThePrompt() {
        var scanner = TerminalStreamScanner()
        let before = "\u{1b}]9;4;1;40\u{07}"
        let prompt = "\u{1b}]133;A\u{1b}\\"
        let after = "\u{1b}]9;4;1;75\u{07}"
        let result = scanner.scan((before + prompt + after).utf8, endsProgressAtPrompt: true)

        XCTAssertEqual(result.events, [.promptStart])
        XCTAssertEqual(result.output, Array((before + "\u{1b}]9;4;0\u{07}" + prompt + after).utf8))
    }

    func testOSC7DecodesPathExactlyOnce() {
        let url = "file://pocketbox/root/projects/release%232%3F%2520%20caf%C3%A9/dir%0Aname"
        XCTAssertEqual(TerminalDirectory.decodeOSC7(url), "/root/projects/release#2?%20 café/dir\nname")
        XCTAssertEqual(TerminalDirectory.decodeOSC7("file:///"), "/")
        XCTAssertEqual(TerminalDirectory.decodeOSC7("/root/projects/raw%20"), "/root/projects/raw%20")
        XCTAssertNil(TerminalDirectory.decodeOSC7("file://pocketbox/root/projects/release#2"))
    }

    func testExportedPromptCallsAnInstalledExecutable() throws {
        let guest = GuestFiles.all(hostname: "pocketbox")
        let helper = "/usr/local/bin/pocketbox-osc7-path"
        let script = String(decoding: try XCTUnwrap(guest.files[helper]), as: UTF8.self)
        let profile = String(decoding: try XCTUnwrap(guest.files["/etc/profile.d/pocketbox.sh"]), as: UTF8.self)

        XCTAssertEqual(guest.modes[helper]?.intValue, 0o755)
        XCTAssertTrue(script.hasPrefix("#!/bin/sh\n"))
        XCTAssertTrue(profile.contains(#"\$(/usr/local/bin/pocketbox-osc7-path \"\$PWD\")"#))
        XCTAssertTrue(profile.contains("\nexport PS1\n"))
    }

    @MainActor
    func testClearScreenPreservesAlternateScreenAndClearsNormalHistory() throws {
        let session = makeSession()
        defer { session.close() }
        let view = session.terminalView
        let rows = try XCTUnwrap(view.terminalInputStateSnapshot()).dimensions.rows
        view.feed(text: String(repeating: "scrollback\r\n", count: rows + 2))
        XCTAssertGreaterThan(try XCTUnwrap(view.terminalContentSnapshot(region: .all)).rows.count, rows)

        view.feed(text: "\u{1b}[?1049h\u{1b}[4;3Hactive TUI")
        let alternate = try XCTUnwrap(view.terminalContentSnapshot(region: .viewport))
        XCTAssertTrue(alternate.inputState.isAlternateBuffer)

        session.clearScreen()

        XCTAssertEqual(view.terminalContentSnapshot(region: .viewport), alternate)
        XCTAssertEqual(view.terminalContentSnapshot(region: .all, buffer: .normal)?.rows.count, rows)
    }

    @MainActor
    func testKeyBarArrowsConsumeStickyModifiersAndRespectCursorMode() {
        let session = makeSession()
        defer { session.close() }
        let view = session.terminalView
        let recorder = TerminalInputRecorder()
        view.terminalDelegate = recorder
        view.feed(text: "\u{1b}[?1h")

        view.controlModifier = true
        session.sendArrow(.left)
        XCTAssertFalse(view.controlModifier)
        session.sendArrow(.right)

        view.controlModifier = true
        view.metaModifier = true
        session.sendArrow(.up)
        XCTAssertFalse(view.controlModifier)
        XCTAssertFalse(view.metaModifier)

        view.metaModifier = true
        session.sendArrow(.left)
        XCTAssertFalse(view.metaModifier)
        XCTAssertEqual(recorder.sent, ["\u{1b}[1;5D", "\u{1b}OC", "\u{1b}[1;7A", "\u{1b}b"])
    }

    @MainActor
    func testSnippetSaveFailureKeepsExistingSnippetsAndAllowsRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let url = directory.appending(path: "snippets.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SnippetStore(url: url)
        let original = store.snippets
        let draft = SnippetStore.Snippet(title: "List files", command: "ls")

        XCTAssertNil(store.loadError)
        XCTAssertFalse(store.upsert(draft))
        XCTAssertNotNil(store.saveError)
        XCTAssertEqual(store.snippets, original)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        XCTAssertTrue(store.upsert(draft))
        XCTAssertNil(store.saveError)
        XCTAssertEqual(SnippetStore(url: url).snippets, original + [draft])
    }

    @MainActor
    func testCorruptSnippetFileReportsLoadErrorAndRejectsEdits() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let corrupt = Data("{".utf8)
        try corrupt.write(to: url)
        let store = SnippetStore(url: url)

        XCTAssertNotNil(store.loadError)
        XCTAssertFalse(store.upsert(SnippetStore.Snippet(title: "List files", command: "ls")))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testBracketedPastePreservesMultilineBytesAndDoesNotMarkACommandRunning() {
        let text = "echo café\n  echo next\r\n"
        let bytes = TerminalPasteInput.bytes(for: text, bracketed: true)
        XCTAssertEqual(bytes, Array(("\u{1b}[200~" + text + "\u{1b}[201~").utf8))

        var activity = ShellActivity()
        _ = activity.handle(.promptEnd)
        activity.userTyped(bytes)
        XCTAssertFalse(activity.isBusy)
        activity.userTyped([0x0D])
        XCTAssertTrue(activity.isBusy)
    }

    func testBracketedPasteCannotEndEarly() {
        let bytes = TerminalPasteInput.bytes(for: "one\u{1b}[201~\ntwo", bracketed: true)
        XCTAssertEqual(bytes, Array("\u{1b}[200~one [201~\ntwo\u{1b}[201~".utf8))
    }

    func testUnbracketedPasteJoinsLinesWithoutSendingReturn() {
        let bytes = TerminalPasteInput.bytes(for: "echo café\r\necho next\recho last\n", bracketed: false)
        XCTAssertEqual(bytes, Array("echo café echo next echo last".utf8))
    }

    func testUnbracketedSingleLinePastePreservesWhitespace() {
        let text = "  echo café  "
        XCTAssertEqual(TerminalPasteInput.bytes(for: text, bracketed: false), Array(text.utf8))
        XCTAssertTrue(TerminalPasteInput.bytes(for: "", bracketed: false).isEmpty)
    }

    @MainActor
    private func makeSession() -> TerminalSession {
        TerminalSession(purpose: "Shell", command: nil, startDirectory: nil,
                        environment: LinuxEnvironment(settings: EnvironmentSettings()),
                        appearance: AppearanceSettings())
    }
}

@MainActor
private final class TerminalInputRecorder: TerminalViewDelegate {
    private(set) var sent: [String] = []

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        sent.append(String(decoding: data, as: UTF8.self))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
