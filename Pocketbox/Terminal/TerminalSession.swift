import Foundation
import Observation
import SwiftTerm
import UIKit

/// Callbacks from a session to the rest of the app (notifications, Safari, haptics).
protocol TerminalSessionHost: AnyObject {
    func session(_ session: TerminalSession, wantsToOpen url: URL, userInitiated: Bool)
    func session(_ session: TerminalSession, finishedCommandAfter duration: TimeInterval, exitCode: Int?)
    func session(_ session: TerminalSession, postedNotification title: String, body: String)
    func sessionRangBell(_ session: TerminalSession)
    func sessionExited(_ session: TerminalSession)
    func sessionPinchedFontSize(by delta: Double)
}

/// One terminal tab: a guest process on a pseudo terminal, plus the SwiftTerm
/// view that renders it. The view is created once and kept for the session's
/// lifetime, so switching tabs or rotating never loses scrollback.
@Observable
final class TerminalSession: NSObject, Identifiable {
    enum Status: Equatable {
        case starting
        case running
        case exited(Int32)
        case failed(String)
    }

    struct Progress: Equatable {
        var fraction: Double?      // nil = indeterminate
        var isError: Bool
    }

    enum Arrow: String {
        case up = "A", down = "B", right = "C", left = "D"
    }

    let id = UUID()
    let createdAt = Date()
    /// What this tab was opened for (recipe name, "Shell", ...).
    let purpose: String
    let startDirectory: String?

    private(set) var status: Status = .starting {
        didSet { isStatusCardDismissed = false }
    }
    private(set) var programTitle: String?
    private(set) var directory: String?
    private(set) var activity = ShellActivity()
    private(set) var progress: Progress? {
        didSet { if progress == nil { isProgressCardDismissed = false } }
    }
    var isProgressCardDismissed = false
    var isStatusCardDismissed = false
    var pendingURL: URL?
    var hasUnseenOutput = false
    private(set) var needsAttention = false
    private(set) var hasUnseenFailure = false
    private(set) var hasKeyboardFocus = false
    /// On screen in some window.
    var isVisible = false {
        didSet {
            if isVisible {
                hasUnseenOutput = false
                needsAttention = false
                hasUnseenFailure = false
            }
        }
    }

    @ObservationIgnored let terminalView: SessionTerminalView
    @ObservationIgnored weak var host: TerminalSessionHost?
    @ObservationIgnored private var lastAttentionAlert: ContinuousClock.Instant?
    @ObservationIgnored private var channel: PBTerminalChannel?
    @ObservationIgnored private var scanner = TerminalStreamScanner()
    @ObservationIgnored private var startupCommand: String?
    @ObservationIgnored private var launchedStartupCommand = false
    @ObservationIgnored private var progressReset: UUID?
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var size = (columns: 80, rows: 24)
    @ObservationIgnored private let environment: LinuxEnvironment
    @ObservationIgnored private let extraEnvironment: [String: String]

    init(purpose: String, command: String?, startDirectory: String?, environment: LinuxEnvironment,
         appearance: AppearanceSettings, extraEnvironment: [String: String] = [:]) {
        self.purpose = purpose
        startupCommand = command
        self.startDirectory = startDirectory
        self.environment = environment
        self.extraEnvironment = extraEnvironment
        let view = SessionTerminalView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), font: appearance.uiFont)
        terminalView = view
        super.init()
        // The key bar is part of the screen layout, so it reserves room above the keyboard.
        view.inputAccessoryView = nil
        view.keyboardFocusChanged = { [weak self] focused in
            self?.hasKeyboardFocus = focused
        }
        terminalView.terminalDelegate = self
        terminalView.optionAsMetaKey = appearance.optionAsMeta
        terminalView.autocorrectionType = .no
        terminalView.autocapitalizationType = .none
        terminalView.smartQuotesType = .no
        terminalView.smartDashesType = .no
        terminalView.smartInsertDeleteType = .no
        terminalView.spellCheckingType = .no
        // Recipes report progress per step, which can be minutes apart; keep the bar until they finish.
        terminalView.progressReportTimeout = nil
        appearance.theme.apply(to: terminalView)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        terminalView.addGestureRecognizer(pinch)
    }

    // MARK: Display

    var title: String {
        if let programTitle, !programTitle.isEmpty, programTitle != "sh", programTitle != "bash" {
            return programTitle
        }
        if let directory { return Formatting.displayPath(directory) }
        return purpose
    }

    var isAlive: Bool {
        guard !isClosed else { return false }
        return switch status {
        case .starting, .running: true
        default: false
        }
    }

    var needsCloseConfirmation: Bool {
        activity.isBusy || progress != nil ||
            (status == .running && launchedStartupCommand && activity.state == .unknown)
    }

    /// Marks a hidden tab and returns whether to alert the user about this bell.
    func noteAttentionBell(at now: ContinuousClock.Instant = .now) -> Bool {
        needsAttention = true
        if let lastAttentionAlert, now - lastAttentionAlert < .seconds(10) { return false }
        lastAttentionAlert = now
        return true
    }

    // MARK: Lifecycle

    func start() {
        guard !isClosed, channel == nil else { return }
        do {
            let channel = try environment.spawnShell(command: startupCommand, startDirectory: startDirectory,
                                                     columns: size.columns, rows: size.rows,
                                                     extraEnvironment: extraEnvironment)
            launchedStartupCommand = startupCommand?.isEmpty == false
            startupCommand = nil
            self.channel = channel
            status = .running
            channel.delegate = self
        } catch {
            status = .failed(error.localizedDescription)
            feedNotice("Could not start a shell: \(error.localizedDescription)")
        }
    }

    /// Starts a fresh shell in the same tab after the previous one exited.
    func restart() {
        guard !isClosed else { return }
        channel?.delegate = nil
        channel?.close()
        channel = nil
        scanner = TerminalStreamScanner()
        activity = ShellActivity()
        needsAttention = false
        hasUnseenFailure = false
        resetProgress()
        let reset = UUID()
        progressReset = reset
        // SwiftTerm posts progress delivery to the main queue, including on a main-actor feed.
        DispatchQueue.main.async { [weak self] in
            guard let self, progressReset == reset else { return }
            progressReset = nil
        }
        programTitle = nil
        terminalView.feed(text: "\u{18}\u{1b}c")
        status = .starting
        start()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        channel?.delegate = nil
        channel?.close()
        channel = nil
        progress = nil
        terminalView.terminalDelegate = nil
        if terminalView.isFirstResponder { _ = terminalView.resignFirstResponder() }
        terminalView.updateUiClosed()
    }

    // MARK: Input helpers (key bar, palette, snippets)

    func send(text: String) {
        terminalView.send(txt: text)
    }

    /// Types a command and presses Return.
    func run(_ command: String) {
        send(text: command + "\r")
    }

    func sendArrow(_ direction: Arrow) {
        if terminalView.controlModifier {
            let modifier = terminalView.metaModifier ? 7 : 5
            terminalView.controlModifier = false
            terminalView.metaModifier = false
            send(text: "\u{1b}[1;\(modifier)\(direction.rawValue)")
            return
        }
        if terminalView.metaModifier {
            terminalView.metaModifier = false
            switch direction {
            case .up, .down: send(text: "\u{1b}[1;3\(direction.rawValue)")
            case .left: send(text: "\u{1b}b")
            case .right: send(text: "\u{1b}f")
            }
            return
        }
        switch direction {
        case .up: terminalView.sendKeyUp()
        case .down: terminalView.sendKeyDown()
        case .left: terminalView.sendKeyLeft()
        case .right: terminalView.sendKeyRight()
        }
    }

    func interrupt() {
        send(text: "\u{03}")
    }

    func paste() {
        terminalView.paste(nil)
    }

    func paste(_ text: String) {
        let bracketed = terminalView.terminalInputStateSnapshot()?.bracketedPasteMode == true
        let bytes = TerminalPasteInput.bytes(for: text, bracketed: bracketed)
        if !bytes.isEmpty { terminalView.send(bytes) }
    }

    func clearScreen() {
        let isAlternateBuffer = terminalView.terminalInputStateSnapshot()?.isAlternateBuffer
        terminalView.selectNone()
        if isAlternateBuffer != true {
            terminalView.feed(text: "\u{18}\u{1b}[2J\u{1b}[H")
        }
        terminalView.clearScrollback()
        if status == .running, activity.state == .atPrompt, progress == nil, isAlternateBuffer == false {
            send(text: "\u{0c}")
        }
    }

    func applyAppearance(_ appearance: AppearanceSettings) {
        appearance.theme.apply(to: terminalView)
        if terminalView.font != appearance.uiFont {
            terminalView.font = appearance.uiFont
        }
        terminalView.optionAsMetaKey = appearance.optionAsMeta
    }

    /// Visible text plus scrollback, for sharing a transcript.
    func transcript() -> String {
        terminalView.selectAll()
        let text = terminalView.getSelection() ?? ""
        terminalView.selectNone()
        return text
    }

    private func feedNotice(_ text: String) {
        terminalView.feed(text: "\r\n\u{1b}[2m\(text)\u{1b}[0m\r\n")
    }

    private func resetProgress() {
        progress = nil
        terminalView.endProgressReport()
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .ended else { return }
        if gesture.scale > 1.15 { host?.sessionPinchedFontSize(by: 1) }
        if gesture.scale < 0.87 { host?.sessionPinchedFontSize(by: -1) }
    }
}

// MARK: - Guest output

extension TerminalSession: @preconcurrency PBTerminalChannelDelegate {
    func channel(_ channel: PBTerminalChannel, didReceiveOutput data: Data) {
        guard channel === self.channel else { return }
        let result = scanner.scan(data, endsProgressAtPrompt: true)
        if !result.output.isEmpty {
            terminalView.feed(byteArray: result.output[...])
        }
        for event in result.events {
            switch event {
            case .openURL(let text):
                if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    pendingURL = url
                    host?.session(self, wantsToOpen: url, userInitiated: false)
                }
            case .applicationCursor:
                break
            case .promptStart, .promptEnd, .commandFinished:
                handleShellEvent(event)
            }
        }
        if !isVisible { hasUnseenOutput = true }
    }

    func handleShellEvent(_ event: TerminalStreamEvent, now: Date = Date()) {
        if activity.isBusy, case .commandFinished(let code?) = event, code != 0, !isVisible {
            hasUnseenFailure = true
        }
        if let duration = activity.handle(event, now: now) {
            host?.session(self, finishedCommandAfter: duration, exitCode: activity.lastExitCode)
        }
    }

    func channel(_ channel: PBTerminalChannel, processDidExitWithCode code: Int32) {
        guard channel === self.channel else { return }
        status = .exited(code)
        resetProgress()
        activity = ShellActivity()
        feedNotice(code == 0 ? "[Session ended]" : "[Session ended with code \(code)]")
        host?.sessionExited(self)
    }
}

// MARK: - SwiftTerm

extension TerminalSession: TerminalViewDelegate {
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        activity.userTyped(data)
        channel?.sendInput(Data(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
        channel?.resize(toColumns: Int32(newCols), rows: Int32(newRows))
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        programTitle = cleaned.isEmpty ? nil : String(cleaned.prefix(60))
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory else { return }
        if let path = TerminalDirectory.decodeOSC7(directory) {
            self.directory = path
        }
    }

    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        guard let url = URL(string: request.link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        host?.session(self, wantsToOpen: url, userInitiated: true)
    }

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        host?.session(self, wantsToOpen: url, userInitiated: true)
    }

    func bell(source: TerminalView) {
        host?.sessionRangBell(self)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
    }

    func clipboardRead(source: TerminalView) -> Data? {
        // Programs must not read the clipboard silently. pbpaste still works.
        nil
    }

    func progressReport(source: TerminalView, report: Terminal.ProgressReport) {
        guard status == .running, progressReset == nil else {
            if report.state != .remove { source.endProgressReport() }
            return
        }
        switch report.state {
        case .remove:
            progress = nil
        case .set, .pause:
            progress = Progress(fraction: Double(report.progress ?? 0) / 100, isError: false)
        case .error:
            progress = Progress(fraction: Double(report.progress ?? 100) / 100, isError: true)
        case .indeterminate:
            progress = Progress(fraction: nil, isError: false)
        }
    }

    func notification(source: TerminalView, title: String, body: String) {
        host?.session(self, postedNotification: title, body: body)
    }
}
