import UserNotifications
import XCTest
@testable import Pocketbox

final class AgentAwarenessTests: XCTestCase {
    func testScannerReadsExitCodesAndMissingExitCodes() {
        var scanner = TerminalStreamScanner()
        let marks = "\u{1b}]133;D;0\u{07}\u{1b}]133;D;23\u{07}\u{1b}]133;D\u{07}\u{1b}]133;D;\u{07}"
        let result = scanner.scan(marks.utf8)

        XCTAssertEqual(result.events, [.commandFinished(0), .commandFinished(23),
                                       .commandFinished(nil), .commandFinished(nil)])
        XCTAssertEqual(result.output, Array(marks.utf8))
    }

    func testScannerReadsExitCodeAtEveryChunkBoundary() {
        let bytes = Array("output\u{1b}]133;D;130\u{1b}\\\u{1b}]133;A\u{07}prompt".utf8)
        for boundary in 1..<bytes.count {
            var scanner = TerminalStreamScanner()
            let first = scanner.scan(bytes[..<boundary])
            let second = scanner.scan(bytes[boundary...])

            XCTAssertEqual(first.events + second.events, [.commandFinished(130), .promptStart])
            XCTAssertEqual(first.output + second.output, bytes)
        }
    }

    func testShellPreservesExitCodeThroughPromptAndDoesNotReportTwice() {
        let start = Date()
        let end = start.addingTimeInterval(20)
        var activity = ShellActivity()
        _ = activity.handle(.promptEnd, now: start)
        activity.userTyped([0x0D], now: start)

        XCTAssertEqual(activity.handle(.commandFinished(1), now: end), 20)
        XCTAssertNil(activity.handle(.promptStart, now: end))
        XCTAssertNil(activity.handle(.promptEnd, now: end))
        XCTAssertEqual(activity.lastExitCode, 1)
        XCTAssertFalse(activity.isBusy)

        activity.userTyped([0x0D], now: end)
        XCTAssertEqual(activity.handle(.promptStart, now: end.addingTimeInterval(20)), 20)
        XCTAssertNil(activity.lastExitCode)
    }

    @MainActor
    func testFailedCommandReportsAnExitCodeAndMarksAnUnseenFailure() {
        let session = makeSession()
        let host = CompletionRecorder()
        session.host = host
        defer { session.close() }

        session.handleShellEvent(.promptEnd)
        session.send(text: "false\r")
        let end = Date().addingTimeInterval(20)
        session.handleShellEvent(.commandFinished(1), now: end)
        session.handleShellEvent(.promptStart, now: end)

        XCTAssertEqual(host.exitCodes, [1])
        XCTAssertTrue(session.hasUnseenFailure)

        session.handleShellEvent(.commandFinished(0))
        XCTAssertTrue(session.hasUnseenFailure)
        session.isVisible = true
        XCTAssertFalse(session.hasUnseenFailure)
        session.send(text: "false\r")
        session.handleShellEvent(.commandFinished(42))
        XCTAssertFalse(session.hasUnseenFailure)

        session.isVisible = false
        session.handleShellEvent(.commandFinished(42))
        XCTAssertFalse(session.hasUnseenFailure)
        session.send(text: "false\r")
        session.handleShellEvent(.commandFinished(1))
        XCTAssertTrue(session.hasUnseenFailure)
        XCTAssertEqual(host.exitCodes, [1])
    }

    @MainActor
    func testBellCooldownIsPerTabAndSurvivesViewing() {
        let first = makeSession()
        let second = makeSession()
        defer {
            first.close()
            second.close()
        }
        let start = ContinuousClock.now

        XCTAssertTrue(first.noteAttentionBell(at: start))
        XCTAssertTrue(first.needsAttention)
        XCTAssertFalse(first.noteAttentionBell(at: start + .seconds(1)))
        XCTAssertTrue(second.noteAttentionBell(at: start + .seconds(1)))

        first.isVisible = true
        XCTAssertFalse(first.needsAttention)
        first.isVisible = false
        XCTAssertFalse(first.noteAttentionBell(at: start + .seconds(9)))
        XCTAssertTrue(first.needsAttention)
        XCTAssertTrue(first.noteAttentionBell(at: start + .seconds(10)))
    }

    @MainActor
    func testInactiveAppUsesNotificationsEvenIfTheTerminalIsOnScreen() {
        typealias Delivery = AppModel.SessionAlertDelivery
        XCTAssertEqual(Delivery(applicationState: .active, isOnScreen: true), .visibleTerminal)
        XCTAssertEqual(Delivery(applicationState: .active, isOnScreen: false), .toast)
        XCTAssertEqual(Delivery(applicationState: .inactive, isOnScreen: true), .notification)
        XCTAssertEqual(Delivery(applicationState: .background, isOnScreen: false), .notification)

        XCTAssertEqual(Notifier.presentationOptions(for: .active), [])
        XCTAssertEqual(Notifier.presentationOptions(for: .inactive), [.banner, .list, .sound])
    }

    @MainActor
    func testSessionAlertNameCleansGuestTextAndFallsBackToPurpose() {
        XCTAssertEqual(Notifier.sessionName(title: " Claude\u{0007}\n Code\u{202E} ", purpose: "Shell"),
                       "Claude Code")
        XCTAssertEqual(Notifier.sessionName(title: " \u{0007}\u{202E} ", purpose: "Codex"), "Codex")
        XCTAssertEqual(Notifier.sessionName(title: "", purpose: "\u{0007}"), "Terminal")
        XCTAssertEqual(Notifier.sessionName(title: String(repeating: "a", count: 80), purpose: "Shell").count, 60)
    }

    @MainActor
    func testTerminalSheetsHideBothDisplayedPanesFromAlertVisibility() throws {
        let scene = SceneState()
        let primary = UUID()
        let secondary = UUID()
        let paneIDs: Set = [primary, secondary]
        scene.selectedID = primary
        scene.splitID = secondary
        scene.isWide = true
        XCTAssertEqual(scene.visibleSessionIDs, paneIDs)

        scene.browserURL = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertTrue(scene.visibleSessionIDs.isEmpty)
        XCTAssertEqual(scene.displayedSessionIDs, paneIDs)
        scene.browserURL = nil

        scene.showPalette = true
        XCTAssertTrue(scene.visibleSessionIDs.isEmpty)
        scene.showPalette = false

        scene.showGuides = true
        XCTAssertTrue(scene.visibleSessionIDs.isEmpty)
        scene.showGuides = false

        scene.shareText = "Output"
        XCTAssertTrue(scene.visibleSessionIDs.isEmpty)
        scene.shareText = nil

        for sheet in [TerminalSheets.Sheet.findInOutput(primary), .attachImage(secondary)] {
            scene.terminalSheets.presented = sheet
            XCTAssertTrue(scene.visibleSessionIDs.isEmpty)
        }

        scene.terminalSheets.presented = nil
        XCTAssertEqual(scene.visibleSessionIDs, paneIDs)
        scene.isWide = false
        XCTAssertEqual(scene.visibleSessionIDs, [primary])
        scene.tab = .settings
        XCTAssertTrue(scene.visibleSessionIDs.isEmpty)
    }

    @MainActor
    func testSplitFocusOutlineContrastsWithEveryTerminalBackground() {
        let themes = TerminalTheme.fixed + [.automatic(isDark: false), .automatic(isDark: true)]
        for theme in themes {
            XCTAssertGreaterThanOrEqual(AccentPalette.contrastRatio(between: theme.focusOutline, and: theme.background),
                                         3, theme.name)
        }
    }

    @MainActor
    func testRevealSelectsTheTabInTheActiveWindowAndScrollsToLatestOutput() throws {
        let center = UNUserNotificationCenter.current()
        let originalDelegate = center.delegate
        defer { center.delegate = originalDelegate }
        let model = AppModel()
        let firstWindow = SceneState()
        let activeWindow = SceneState()
        let first = model.sessions.open()
        let target = model.sessions.open()
        defer {
            model.close(first)
            model.close(target)
        }
        firstWindow.selectedID = first.id
        activeWindow.selectedID = first.id
        model.register(firstWindow, phase: .active)
        model.register(activeWindow, phase: .active)
        activeWindow.tab = .dashboard
        activeWindow.browserURL = try XCTUnwrap(URL(string: "https://example.com"))
        activeWindow.showGuides = true
        activeWindow.showPalette = true
        activeWindow.shareText = "Output"
        activeWindow.terminalSheets.presented = .findInOutput(first.id)

        let rows = try XCTUnwrap(target.terminalView.terminalInputStateSnapshot()).dimensions.rows
        target.terminalView.feed(text: String(repeating: "output\r\n", count: rows + 2))
        target.terminalView.scroll(toPosition: 0)
        XCTAssertTrue(target.terminalView.canScroll)

        model.reveal(sessionID: target.id)

        XCTAssertEqual(firstWindow.selectedID, first.id)
        XCTAssertEqual(activeWindow.tab, .terminal)
        XCTAssertEqual(activeWindow.focusedSessionID, target.id)
        XCTAssertNil(activeWindow.browserURL)
        XCTAssertFalse(activeWindow.showGuides)
        XCTAssertFalse(activeWindow.showPalette)
        XCTAssertNil(activeWindow.shareText)
        XCTAssertNil(activeWindow.terminalSheets.presented)
        XCTAssertEqual(target.terminalView.scrollPosition, 1)
    }

    @MainActor
    func testRevealWaitsForAnActiveWindowAndIgnoresStaleSessions() {
        let center = UNUserNotificationCenter.current()
        let originalDelegate = center.delegate
        defer { center.delegate = originalDelegate }
        let model = AppModel()
        let window = SceneState()
        let session = model.sessions.open()
        window.tab = .settings
        model.register(window, phase: .inactive)

        model.reveal(sessionID: session.id)
        XCTAssertEqual(window.tab, .settings)
        model.setPhase(.active, for: window)
        XCTAssertEqual(window.tab, .terminal)
        XCTAssertEqual(window.focusedSessionID, session.id)

        model.close(session)
        window.tab = .settings
        model.reveal(sessionID: session.id)
        model.reveal(sessionID: UUID())
        XCTAssertEqual(window.tab, .settings)
        XCTAssertNil(window.focusedSessionID)
    }

    @MainActor
    private func makeSession() -> TerminalSession {
        TerminalSession(purpose: "Shell", command: nil, startDirectory: nil,
                        environment: LinuxEnvironment(settings: EnvironmentSettings()),
                        appearance: AppearanceSettings())
    }
}

@MainActor
private final class CompletionRecorder: TerminalSessionHost {
    private(set) var exitCodes: [Int?] = []

    func session(_ session: TerminalSession, finishedCommandAfter duration: TimeInterval, exitCode: Int?) {
        exitCodes.append(exitCode)
    }

    func session(_ session: TerminalSession, wantsToOpen url: URL, userInitiated: Bool) {}
    func session(_ session: TerminalSession, postedNotification title: String, body: String) {}
    func sessionRangBell(_ session: TerminalSession) {}
    func sessionExited(_ session: TerminalSession) {}
    func sessionPinchedFontSize(by delta: Double) {}
}
