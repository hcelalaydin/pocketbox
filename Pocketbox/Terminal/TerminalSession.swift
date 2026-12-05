import Foundation
import Observation
import SwiftTerm
import UIKit

/// Callbacks from a session to the rest of the app (notifications, Safari, haptics).
protocol TerminalSessionHost: AnyObject {
    func session(_ session: TerminalSession, wantsToOpen url: URL, userInitiated: Bool)
    func session(_ session: TerminalSession, finishedCommandAfter duration: TimeInterval)
    func session(_ session: TerminalSession, postedNotification title: String, body: String)
    func sessionRangBell(_ session: TerminalSession)
    func sessionExited(_ session: TerminalSession)
    func sessionRequestsFontSizeChange(_ delta: Double)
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

    let id = UUID()
    let createdAt = Date()
    /// What this tab was opened for (recipe name, "Shell", ...).
    let purpose: String
    let command: String?
    let startDirectory: String?

    private(set) var status: Status = .starting
    private(set) var programTitle: String?
    private(set) var directory: String?
    private(set) var activity = ShellActivity()
    private(set) var progress: Progress?
    var pendingURL: URL?
    var hasUnseenOutput = false
    private(set) var hasKeyboardFocus = false
    /// On screen in some window.
    var isVisible = false { didSet { if isVisible { hasUnseenOutput = false } } }

    @ObservationIgnored let terminalView: TerminalView
    @ObservationIgnored weak var host: TerminalSessionHost?
    @ObservationIgnored private var channel: PBTerminalChannel?
    @ObservationIgnored private var scanner = TerminalStreamScanner()
    @ObservationIgnored private(set) var applicationCursor = false
    @ObservationIgnored private var size = (columns: 80, rows: 24)
    @ObservationIgnored private let environment: LinuxEnvironment
    @ObservationIgnored private let extraEnvironment: [String: String]

    init(purpose: String, command: String?, startDirectory: String?, environment: LinuxEnvironment,
         appearance: AppearanceSettings, extraEnvironment: [String: String] = [:]) {
        self.purpose = purpose
        self.command = command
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
        switch status {
        case .starting, .running: true
        default: false
        }
    }

    // MARK: Lifecycle

    func start() {
        do {
            let channel = try environment.spawnShell(command: command, startDirectory: startDirectory,
                                                     columns: size.columns, rows: size.rows,
                                                     extraEnvironment: extraEnvironment)
            self.channel = channel
            channel.delegate = self
            status = .running
        } catch {
            status = .failed(error.localizedDescription)
            feedNotice("Could not start a shell: \(error.localizedDescription)")
        }
    }

    /// Starts a fresh shell in the same tab after the previous one exited.
    func restart() {
        channel?.close()
        channel = nil
        scanner = TerminalStreamScanner()
        activity = ShellActivity()
        progress = nil
        programTitle = nil
        terminalView.feed(text: "\u{1b}c")
        status = .starting
        start()
    }

    func close() {
        channel?.close()
        channel = nil
    }

    // MARK: Input helpers (key bar, palette, snippets)

    func send(text: String) {
        terminalView.send(txt: text)
    }

    /// Types a command and presses Return.
    func run(_ command: String) {
        send(text: command + "\r")
    }

    func sendArrow(_ direction: Character) {
        let prefix = applicationCursor ? "\u{1b}O" : "\u{1b}["
        send(text: prefix + String(direction))
    }

    func interrupt() {
        send(text: "\u{03}")
    }

    func paste() {
        terminalView.paste(nil)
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

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .ended else { return }
        if gesture.scale > 1.15 { host?.sessionRequestsFontSizeChange(1) }
        if gesture.scale < 0.87 { host?.sessionRequestsFontSizeChange(-1) }
    }
}

// MARK: - Guest output

extension TerminalSession: @preconcurrency PBTerminalChannelDelegate {
    func channel(_ channel: PBTerminalChannel, didReceiveOutput data: Data) {
        guard channel === self.channel else { return }
        let result = scanner.scan(data)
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
            case .applicationCursor(let enabled):
                applicationCursor = enabled
            case .promptStart, .promptEnd:
                if let duration = activity.handle(event) {
                    host?.session(self, finishedCommandAfter: duration)
                }
            }
        }
        if !isVisible { hasUnseenOutput = true }
    }

    func channel(_ channel: PBTerminalChannel, processDidExitWithCode code: Int32) {
        guard channel === self.channel else { return }
        status = .exited(code)
        progress = nil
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
        if let url = URL(string: directory), url.scheme == "file" {
            self.directory = url.path
        } else {
            self.directory = directory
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
