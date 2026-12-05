import Foundation
import Observation
import SwiftUI
import UIKit
import GameController

/// The app's single source of truth. Owns Linux, the tabs and every service,
/// and implements the callbacks sessions make into the rest of the app.
/// Window-specific state (selected tab, panes, browser) lives in SceneState.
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

    var toast: Toast?
    /// A question from Linux waiting for the user (network scans). Shown in the active window.
    var consentRequest: ConsentRequest?

    struct ConsentRequest: Identifiable {
        let id: UUID
        let title: String
        let message: String
        var allowTitle = "Allow"
        var denyTitle = "Don't Allow"
        let reply: @MainActor (Bool) -> Void
    }
    var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "onboarding.done") }
    }
    private(set) var hardwareKeyboardConnected = GCKeyboard.coalesced != nil

    let settings = EnvironmentSettings()
    let appearance = AppearanceSettings()
    let environment: LinuxEnvironment
    let sessions: SessionStore
    let ports = PortMonitor()
    let recipes = RecipeStore()
    let snippets = SnippetStore()
    let journal = SessionJournal()
    let discovery = DeviceDiscovery()
    let bridge: GuestBridge
    let keepAlive: KeepAliveManager
    @ObservationIgnored let notifier = Notifier()

    /// Open windows. The most recently active one receives app-initiated actions.
    @ObservationIgnored private var scenes = NSHashTable<SceneState>.weakObjects()
    @ObservationIgnored private(set) weak var activeScene: SceneState?

    init() {
        environment = LinuxEnvironment(settings: settings)
        sessions = SessionStore(environment: environment, appearance: appearance)
        keepAlive = KeepAliveManager(journal: journal)
        bridge = GuestBridge(discovery: discovery)
        hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "onboarding.done")
        sessions.host = self
        keepAlive.configure { [weak self] in (self?.sessions.busyCount ?? 0) > 0 }
        ports.onNewPort = { [weak self] port in self?.announce(port) }
        bridge.onOpenURL = { [weak self] url in self?.open(url, in: nil, fromProgram: true) }
        bridge.onNotify = { [weak self] title, body in self?.notifier.post(title: title, body: body) }
        bridge.onNetworkChange = { PBRuntime.shared().refreshDNS() }
        bridge.askConsent = { [weak self] title, message in
            await self?.askConsent(title: title, message: message) ?? false
        }
        environment.extraMounts = [GuestBridge.guestPath: GuestBridge.hostDirectory]
        NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hardwareKeyboardConnected = true }
        }
        NotificationCenter.default.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hardwareKeyboardConnected = GCKeyboard.coalesced != nil }
        }
    }

    // MARK: Windows

    func register(_ scene: SceneState) {
        scenes.add(scene)
        if activeScene == nil { activeScene = scene }
        if scene.selectedID == nil {
            scene.selectedID = sessions.sessions.first { id in !allScenes.contains { $0 !== scene && $0.visibleSessionIDs.contains(id.id) } }?.id
                ?? sessions.sessions.last?.id
        }
        updateVisibility()
    }

    func unregister(_ scene: SceneState) {
        scenes.remove(scene)
        if activeScene === scene { activeScene = allScenes.first }
        updateVisibility()
    }

    func activate(_ scene: SceneState) {
        activeScene = scene
        scene.reclaimToken += 1
    }

    var allScenes: [SceneState] { scenes.allObjects }

    private func target(_ scene: SceneState?) -> SceneState? { scene ?? activeScene ?? allScenes.first }

    /// The window that shows app-wide questions.
    func isActive(_ scene: SceneState) -> Bool { target(nil) === scene }

    /// Marks which sessions are on screen somewhere (for unseen-output dots).
    func updateVisibility() {
        let visible = allScenes.reduce(into: Set<UUID>()) { $0.formUnion($1.visibleSessionIDs) }
        for session in sessions.sessions { session.isVisible = visible.contains(session.id) }
    }

    func isOnScreen(_ session: TerminalSession) -> Bool {
        UIApplication.shared.applicationState == .active && session.isVisible
    }

    // MARK: Startup

    @ObservationIgnored private var launched = false

    func launch() {
        guard !launched else { return }
        launched = true
        bridge.prepare()
        environment.start()
        if hasCompletedOnboarding && sessions.sessions.isEmpty {
            let session = sessions.open()
            for scene in allScenes where scene.selectedID == nil { scene.selectedID = session.id }
        }
    }

    /// Called when Linux reaches the running state.
    func linuxDidStart() {
        sessions.startPendingSessions()
        ports.start()
        bridge.start()
        bridge.refreshNetwork()
        keepAlive.beginIfPossible()
    }

    // MARK: Tabs

    @discardableResult
    func newTab(directory: String? = nil, in scene: SceneState? = nil, split: Bool = false) -> TerminalSession {
        let session = sessions.open(directory: directory)
        journal.record(.sessionStarted, directory.map { "Shell in \(Formatting.displayPath($0))" } ?? "New shell")
        place(session, in: scene, split: split)
        keepAlive.beginIfPossible()
        return session
    }

    func run(recipe: Recipe, in scene: SceneState? = nil) {
        guard environment.phase.isRunning else {
            showToast("Linux is still starting. Try again in a moment.", symbol: "hourglass")
            return
        }
        // App Review 5.1.2(i): say what the tool will share with its vendor, and get a yes first.
        let noticeKey = "recipe.dataNotice.accepted.\(recipe.id)"
        if !recipe.dataNotice.isEmpty, !UserDefaults.standard.bool(forKey: noticeKey) {
            Task {
                guard await ask(title: "Before you install \(recipe.name)", message: recipe.dataNotice,
                                allowTitle: "Continue", denyTitle: "Cancel") else { return }
                UserDefaults.standard.set(true, forKey: noticeKey)
                run(recipe: recipe, in: scene)
            }
            return
        }
        do {
            let command = try recipes.prepareRun(recipe, in: environment)
            let session = sessions.open(purpose: recipe.name, command: command, extraEnvironment: ["PB_QUIET": "1"])
            place(session, in: scene, split: false)
            journal.record(.recipeRun, recipe.name)
            notifier.requestAuthorizationIfNeeded()
            keepAlive.beginIfPossible()
        } catch {
            showToast("Could not start the recipe: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
        }
    }

    /// Runs a one-off command in a new tab, e.g. "Extract here" in Files or a network scan.
    func runInNewTab(_ command: String, title: String, directory: String?, in scene: SceneState? = nil) {
        let session = sessions.open(purpose: title, command: command, directory: directory, extraEnvironment: ["PB_QUIET": "1"])
        place(session, in: scene, split: false)
    }

    private func place(_ session: TerminalSession, in scene: SceneState?, split: Bool) {
        guard let scene = target(scene) else { return }
        scene.tab = .terminal
        if split && scene.isWide {
            scene.splitID = session.id
            scene.focusedPane = .secondary
        } else {
            scene.show(session.id)
        }
        updateVisibility()
    }

    func close(_ session: TerminalSession) {
        let index = sessions.sessions.firstIndex { $0.id == session.id }
        sessions.close(session)
        let remaining = sessions.sessions
        for scene in allScenes {
            if scene.splitID == session.id {
                scene.splitID = nil
                scene.focusedPane = .primary
            }
            if scene.selectedID == session.id {
                if let split = scene.splitID {
                    scene.selectedID = split
                    scene.splitID = nil
                } else if let index, !remaining.isEmpty {
                    scene.selectedID = remaining[min(index, remaining.count - 1)].id
                } else {
                    scene.selectedID = nil
                }
            }
        }
        updateVisibility()
    }

    // MARK: Links

    /// Opens a link. With the in-app browser on, local dev servers go to the
    /// side preview on iPad and everything else to a Safari sheet inside the app.
    func open(_ url: URL, in scene: SceneState? = nil, fromProgram: Bool = false, forceSafari: Bool = false) {
        if !forceSafari, appearance.openLinksInApp, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           let scene = target(scene) {
            if !Self.isLocal(url) {
                scene.browserURL = url
            } else if !Distribution.previewsLocalServersInApp {
                UIApplication.shared.open(url)
            } else if scene.isWide, scene.tab == .terminal {
                scene.previewURL = url
            } else {
                scene.browserURL = url
            }
        } else {
            UIApplication.shared.open(url)
        }
        if fromProgram && UIApplication.shared.applicationState != .active {
            notifier.post(title: "A program wants to open a page", body: url.host() ?? url.absoluteString)
        }
    }

    /// Asks the user in the active window. One question at a time; later ones wait their turn.
    func askConsent(title: String, message: String) async -> Bool {
        guard appearance.askBeforeNetworkScan else { return true }
        return await ask(title: title, message: message)
    }

    func ask(title: String, message: String, allowTitle: String = "Allow", denyTitle: String = "Don't Allow") async -> Bool {
        while consentRequest != nil { try? await Task.sleep(for: .milliseconds(250)) }
        if UIApplication.shared.applicationState != .active {
            notifier.post(title: "Linux is waiting for you", body: title)
        }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            consentRequest = ConsentRequest(id: id, title: title, message: message,
                                            allowTitle: allowTitle, denyTitle: denyTitle) { [weak self] allowed in
                // Answer once, even if the alert reports its dismissal as well.
                guard let self, self.consentRequest?.id == id else { return }
                self.consentRequest = nil
                continuation.resume(returning: allowed)
            }
            // Unanswered questions count as "Don't Allow", so a program cannot
            // keep the app waiting forever.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(120))
                if let request = self?.consentRequest, request.id == id { request.reply(false) }
            }
        }
    }

    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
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
        notifier.post(title: "Server running on port \(port.port)", body: "Open http://localhost:\(port.port) to see it.")
        showToast("Server on port \(port.port)", symbol: "network", actionTitle: "Open") { [weak self] in
            self?.open(port.localURL)
        }
    }

    // MARK: App lifecycle

    func appDidEnterBackground() {
        keepAlive.appDidEnterBackground(runningSessions: sessions.aliveCount)
        ports.stop()
    }

    func appDidBecomeActive() {
        keepAlive.appWillEnterForeground()
        if environment.phase.isRunning {
            ports.start()
            bridge.refreshNetwork()
        }
        PBRuntime.shared().refreshDNS()
        UNUserNotificationCenterBadge.clear()
    }
}

// MARK: - Session callbacks

extension AppModel: TerminalSessionHost {
    func session(_ session: TerminalSession, wantsToOpen url: URL, userInitiated: Bool) {
        open(url, fromProgram: !userInitiated)
    }

    func session(_ session: TerminalSession, finishedCommandAfter duration: TimeInterval) {
        notifier.post(title: "Command finished", body: "\(session.title) finished after \(Formatting.duration(duration)).",
                      sessionID: session.id)
        if !isOnScreen(session) {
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

import UserNotifications

enum UNUserNotificationCenterBadge {
    @MainActor static func clear() {
        UNUserNotificationCenter.current().setBadgeCount(0)
    }
}
