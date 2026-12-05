import XCTest

final class TerminalStreamScannerTests: XCTestCase {
    func testPassesPlainTextThrough() {
        var scanner = TerminalStreamScanner()
        let result = scanner.scan(Array("hello\r\n".utf8))
        XCTAssertEqual(result.output, Array("hello\r\n".utf8))
        XCTAssertTrue(result.events.isEmpty)
    }

    func testSwallowsOpenURLSequenceAcrossChunks() {
        var scanner = TerminalStreamScanner()
        let full = Array("a\u{1b}]6464;open;https://claude.ai/x\u{07}b".utf8)
        let first = scanner.scan(full[0..<10])
        let second = scanner.scan(full[10...])
        XCTAssertEqual(first.output + second.output, Array("ab".utf8))
        XCTAssertEqual(first.events + second.events, [.openURL("https://claude.ai/x")])
    }

    func testPromptMarksArePassedThroughAndReported() {
        var scanner = TerminalStreamScanner()
        let input = Array("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{1b}\\".utf8)
        let result = scanner.scan(input)
        XCTAssertEqual(result.output, input)
        XCTAssertEqual(result.events, [.promptStart, .promptEnd])
    }

    func testApplicationCursorMode() {
        var scanner = TerminalStreamScanner()
        XCTAssertEqual(scanner.scan(Array("\u{1b}[?1h".utf8)).events, [.applicationCursor(true)])
        XCTAssertEqual(scanner.scan(Array("\u{1b}[?1049;1l".utf8)).events, [.applicationCursor(false)])
        XCTAssertEqual(scanner.scan(Array("\u{1b}[?25h".utf8)).events, [])
    }

    func testOtherEscapesUntouched() {
        var scanner = TerminalStreamScanner()
        let input = Array("\u{1b}[1;32mok\u{1b}[0m\u{1b}]0;title\u{07}\u{1b}=".utf8)
        XCTAssertEqual(scanner.scan(input).output, input)
    }
}

final class ShellActivityTests: XCTestCase {
    func testLongCommandIsReported() {
        var activity = ShellActivity()
        let start = Date()
        _ = activity.handle(.promptStart, now: start)
        activity.userTyped(Array("npm install\r".utf8), now: start)
        XCTAssertTrue(activity.isBusy)
        XCTAssertEqual(activity.handle(.promptStart, now: start.addingTimeInterval(42)), 42)
        XCTAssertFalse(activity.isBusy)
    }

    func testShortCommandIsNotReported() {
        var activity = ShellActivity()
        let start = Date()
        _ = activity.handle(.promptStart, now: start)
        activity.userTyped(Array("ls\r".utf8), now: start)
        XCTAssertNil(activity.handle(.promptStart, now: start.addingTimeInterval(1)))
    }
}

final class RecipeManifestTests: XCTestCase {
    func testParsesHeader() {
        let script = """
        #!/bin/sh
        # name: Claude Code
        # summary: First line.
        # summary: Second line.
        # category: AI coding
        # network: yes
        # runs: apk add bash
        # runs: apk add claude-code
        # data: Sends prompts to the vendor.
        # data: Under your account.
        # order: 10
        # ---
        # name: ignored after the separator
        echo hi
        """
        let recipe = Recipe.parse(id: "claude-code", script: script)
        XCTAssertEqual(recipe.name, "Claude Code")
        XCTAssertEqual(recipe.summary, "First line. Second line.")
        XCTAssertEqual(recipe.category, "AI coding")
        XCTAssertTrue(recipe.needsNetwork)
        XCTAssertEqual(recipe.runs, ["apk add bash", "apk add claude-code"])
        XCTAssertEqual(recipe.dataNotice, "Sends prompts to the vendor. Under your account.")
        XCTAssertEqual(recipe.order, 10)
    }

    func testScriptWithoutHeader() {
        let recipe = Recipe.parse(id: "plain", script: "echo hi\n")
        XCTAssertEqual(recipe.name, "plain")
        XCTAssertFalse(recipe.needsNetwork)
        XCTAssertTrue(recipe.dataNotice.isEmpty)
    }

    func testMakeID() {
        XCTAssertEqual(Recipe.makeID(from: "My Rust Setup!"), "my-rust-setup")
    }
}

final class FormattingTests: XCTestCase {
    func testDuration() {
        XCTAssertEqual(Formatting.duration(4), "4s")
        XCTAssertEqual(Formatting.duration(133), "2m 13s")
        XCTAssertEqual(Formatting.duration(3900), "1h 05m")
    }

    func testShellQuote() {
        XCTAssertEqual(Formatting.shellQuote("plain-name.txt"), "plain-name.txt")
        XCTAssertEqual(Formatting.shellQuote("it's here"), "'it'\\''s here'")
    }

    func testDisplayPath() {
        XCTAssertEqual(Formatting.displayPath("/root/projects/app"), "~/projects/app")
        XCTAssertEqual(Formatting.displayPath("/etc"), "/etc")
    }

    func testHostname() {
        XCTAssertEqual(Formatting.sanitizedHostname("My iPhone!"), "my-iphone")
        XCTAssertEqual(Formatting.sanitizedHostname("  "), "pocketbox")
    }

    func testEnvNames() {
        XCTAssertTrue(Formatting.isValidEnvName("ANTHROPIC_API_KEY"))
        XCTAssertFalse(Formatting.isValidEnvName("1BAD"))
        XCTAssertFalse(Formatting.isValidEnvName("BAD-NAME"))
    }
}
