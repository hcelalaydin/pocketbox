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
}
