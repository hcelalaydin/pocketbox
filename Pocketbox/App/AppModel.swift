import Foundation
import Observation
import SwiftUI
import UIKit

/// The app's single source of truth. Owns Linux, the tabs and every service,
/// and implements the callbacks sessions make into the rest of the app.
@Observable
final class AppModel {
    enum Tab: String, Hashable, CaseIterable {
        case terminal, dashboard, files, recipes, settings
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var message: String
        var symbol: String
        var actionTitle: String?
        var action: (@MainActor () -> Void)?
        static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
    }

    /// A URL a guest program wants to open; the user confirms first.
    struct LinkRequest: Identifiable {
        let id = UUID()
        let url: URL
        let sessionTitle: String
    }

    var tab: Tab = .terminal
    var toast: Toast?
    var linkRequest: LinkRequest?
    var showPalette = false
    /// A guest directory the Files tab should open next (from "Show in Files").
    var filesPath: String?
    var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "onboarding.done") }
    }

    let settings = EnvironmentSettings()
    let appearance = AppearanceSettings()
    let environment: LinuxEnvironment
    let sessions: SessionStore
    let ports = PortMonitor()
    let recipes = RecipeStore()
    let snippets = SnippetStore()
    let journal = SessionJournal()
    let keepAlive: KeepAliveManager
    @ObservationIgnored let notifier = Notifier()

    init() {
        environment = LinuxEnvironment(settings: settings)
        sessions = SessionStore(environment: environment, appearance: appearance)
        keepAlive = KeepAliveManager(journal: journal)
        hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "onboarding.done")
        sessions.host = self
        keepAlive.configure { [weak self] in (self?.sessions.busyCount ?? 0) > 0 }
        ports.onNewPort = { [weak self] port in self?.announce(port) }
    }

    // MARK: Startup

    func launch() {
        environment.start()
        if hasCompletedOnboarding && sessions.sessions.isEmpty {
            sessions.open()
        }
    }

    /// Called when Linux reaches the running state.
    func linuxDidStart() {
        sessions.startPendingSessions()
        ports.start()
        keepAlive.beginIfPossible()
    }

    // MARK: Actions

    func newTab(directory: String? = nil) {
        sessions.open(directory: directory)
        journal.record(.sessionStarted, directory.map { "Shell in \(Formatting.displayPath($0))" } ?? "New shell")
        tab = .terminal
        keepAlive.beginIfPossible()
    }

    func run(recipe: Recipe) {
        guard environment.phase.isRunning else {
            showToast("Linux is still starting. Try again in a moment.", symbol: "hourglass")
            return
        }
        do {
            let command = try recipes.prepareRun(recipe, in: environment)
            sessions.open(purpose: recipe.name, command: command, extraEnvironment: ["PB_QUIET": "1"])
            journal.record(.recipeRun, recipe.name)
            notifier.requestAuthorizationIfNeeded()
            tab = .terminal
            keepAlive.beginIfPossible()
        } catch {
            showToast("Could not start the recipe: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
        }
    }

    /// Runs a one-off command in a new tab, e.g. "Extract here" in Files.
    func runInNewTab(_ command: String, title: String, directory: String?) {
        sessions.open(purpose: title, command: command, directory: directory, extraEnvironment: ["PB_QUIET": "1"])
        tab = .terminal
    }

    func open(_ url: URL) {
        UIApplication.shared.open(url)
    }

    func showToast(_ message: String, symbol: String = "info.circle", actionTitle: String? = nil,
                   action: (@MainActor () -> Void)? = nil) {
        let toast = Toast(message: message, symbol: symbol, actionTitle: actionTitle, action: action)
        withAnimation(.snappy) { self.toast = toast }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(actionTitle == nil ? 3 : 7))
            if self?.toast?.id == toast.id { withAnimation(.snappy) { self?.toast = nil } }
        }
    }

    private func announce(_ port: PortMonitor.Port) {
        journal.record(.serverStarted, "Port \(port.port)" + (port.hint.map { " (\($0))" } ?? ""))
        notifier.post(title: "Server running on port \(port.port)", body: "Open http://localhost:\(port.port) in Safari.")
        showToast("Server on port \(port.port)", symbol: "network", actionTitle: "Open in Safari") { [weak self] in
            self?.open(port.localURL)
        }
    }

    // MARK: Scene phase

    func sceneDidEnterBackground() {
        keepAlive.appDidEnterBackground(runningSessions: sessions.aliveCount)
        ports.stop()
    }

    func sceneDidBecomeActive() {
        keepAlive.appWillEnterForeground()
        environment.phase.isRunning ? ports.start() : ()
        PBRuntime.shared().refreshDNS()
        UIApplication.shared.applicationIconBadgeNumber = 0
    }
}

// MARK: - Session callbacks

extension AppModel: TerminalSessionHost {
    func session(_ session: TerminalSession, wantsToOpen url: URL, userInitiated: Bool) {
        if userInitiated {
            open(url)
        } else {
            // Programs (claude login, xdg-open) ask; the user decides.
            linkRequest = LinkRequest(url: url, sessionTitle: session.title)
            notifier.post(title: "\(session.title) wants to open a link", body: url.host() ?? url.absoluteString,
                          sessionID: session.id)
        }
    }

    func session(_ session: TerminalSession, finishedCommandAfter duration: TimeInterval) {
        notifier.post(title: "Command finished", body: "\(session.title) finished after \(Formatting.duration(duration)).",
                      sessionID: session.id)
        if !session.isSelected || tab != .terminal {
            showToast("\(session.title) finished (\(Formatting.duration(duration)))", symbol: "checkmark.circle")
        }
    }

    func session(_ session: TerminalSession, postedNotification title: String, body: String) {
        notifier.post(title: title.isEmpty ? session.title : title, body: body, sessionID: session.id)
    }

    func sessionRangBell(_ session: TerminalSession) {
        if UIApplication.shared.applicationState == .active {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            notifier.post(title: session.title, body: "Needs your attention.", sessionID: session.id)
        }
    }

    func sessionExited(_ session: TerminalSession) {}

    func sessionRequestsFontSizeChange(_ delta: Double) {
        appearance.adjustFontSize(by: delta)
        sessions.applyAppearance()
    }
}
