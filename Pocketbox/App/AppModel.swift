import Darwin
import Foundation
import Observation
import SwiftUI
import UIKit
import UserNotifications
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
        var message: AttributedString
        var symbol: String
        var actionTitle: String?
        var sessionID: UUID?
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
        didSet {
            if hasCompletedOnboarding { UserDefaults.standard.set(true, forKey: "onboarding.done") }
        }
    }
    var isReplayingWelcome: Bool {
        !hasCompletedOnboarding && UserDefaults.standard.bool(forKey: "onboarding.done")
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
    let notifier = Notifier()

    /// Open windows. The most recently active one receives app-initiated actions.
    @ObservationIgnored private var scenes = NSHashTable<SceneState>.weakObjects()
    @ObservationIgnored private var activationOrder: [UUID] = []
    @ObservationIgnored private var pendingRevealID: UUID?
    private(set) var activeSceneID: UUID?

    init() {
        environment = LinuxEnvironment(settings: settings)
        sessions = SessionStore(environment: environment, appearance: appearance)
        keepAlive = KeepAliveManager(journal: journal)
        bridge = GuestBridge(discovery: discovery)
        hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "onboarding.done")
        sessions.host = self
        notifier.onOpenSession = { [weak self] id in self?.reveal(sessionID: id) }
        UNUserNotificationCenter.current().delegate = notifier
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

    func register(_ scene: SceneState, phase: ScenePhase) {
        scenes.add(scene)
        if scene.selectedID == nil {
            scene.selectedID = sessions.sessions.first { session in
                !allScenes.contains { $0 !== scene && $0.displayedSessionIDs.contains(session.id) }
            }?.id
                ?? sessions.sessions.last?.id
        }
        setPhase(phase, for: scene)
    }

    func unregister(_ scene: SceneState) {
        scenes.remove(scene)
        activationOrder.removeAll { $0 == scene.id }
        scene.phase = .background
        scene.window = nil
        updateActiveScene()
        updateVisibility()
    }

    func setPhase(_ phase: ScenePhase, for scene: SceneState) {
        guard scenes.contains(scene) else { return }
        let becameActive = phase == .active && scene.phase != .active
        scene.phase = phase
        if becameActive { recordActivation(of: scene) }
        updateActiveScene()
        if becameActive, let id = pendingRevealID {
            pendingRevealID = nil
            reveal(sessionID: id)
        }
        updateVisibility()
    }

    func didBecomeKey(_ scene: SceneState) {
        guard scene.phase == .active, !isActive(scene) else { return }
        recordActivation(of: scene)
        updateActiveScene()
        updateVisibility()
    }

    private func recordActivation(of scene: SceneState) {
        activationOrder.removeAll { $0 == scene.id }
        activationOrder.append(scene.id)
        scene.reclaimToken += 1
    }

    private func updateActiveScene() {
        let activeIDs = Set(allScenes.filter { $0.phase == .active }.map(\.id))
        activeSceneID = activationOrder.last { activeIDs.contains($0) }
    }

    var allScenes: [SceneState] { scenes.allObjects }

    private func target(_ scene: SceneState?) -> SceneState? {
        if let scene, scenes.contains(scene) { return scene }
        let scenes = allScenes
        return scenes.first { $0.id == (activeSceneID ?? activationOrder.last) } ?? scenes.first
    }

    /// The window that shows app-wide questions.
    func isActive(_ scene: SceneState) -> Bool { activeSceneID == scene.id }

    /// Handles notification taps and the Show action in session toasts.
    func reveal(sessionID: UUID) {
        guard let session = sessions.session(sessionID) else { return }
        guard let scene = target(nil), isActive(scene) else {
            // iOS can deliver a tap before the window becomes active.
            pendingRevealID = sessionID
            return
        }
        scene.reveal(sessionID)
        session.terminalView.scroll(toPosition: 1)
        updateVisibility()
    }

    /// Marks which sessions are on screen somewhere and dismisses their alerts.
    func updateVisibility() {
        let visible = allScenes.reduce(into: Set<UUID>()) { ids, scene in
            if scene.phase != .background { ids.formUnion(scene.visibleSessionIDs) }
        }
        for session in sessions.sessions { session.isVisible = visible.contains(session.id) }
        if let id = toast?.sessionID, visible.contains(id) || sessions.session(id) == nil {
            setToast(nil)
        }
    }

    func isOnScreen(_ session: TerminalSession) -> Bool {
        guard let window = session.terminalView.window, let state = window.windowScene?.activationState,
              state == .foregroundActive || state == .foregroundInactive else { return false }
        return allScenes.contains { scene in
            scene.phase != .background && scene.window === window && scene.visibleSessionIDs.contains(session.id)
        }
    }

    enum SessionAlertDelivery {
        case visibleTerminal, toast, notification

        init(applicationState: UIApplication.State, isOnScreen: Bool) {
            guard applicationState == .active else {
                self = .notification
                return
            }
            self = isOnScreen ? .visibleTerminal : .toast
        }
    }

    private func alertDelivery(for session: TerminalSession) -> SessionAlertDelivery {
        SessionAlertDelivery(applicationState: UIApplication.shared.applicationState, isOnScreen: isOnScreen(session))
    }

    // MARK: Startup

    enum OnboardingCompletion: Equatable {
        case waitForLinux, finishWithoutSession, finishWithSession

        init(phase: LinuxEnvironment.Phase, isReplay: Bool) {
            if isReplay {
                self = .finishWithoutSession
                return
            }
            switch phase {
            case .idle, .unpacking, .booting: self = .waitForLinux
            case .failed: self = .finishWithoutSession
            case .running: self = .finishWithSession
            }
        }
    }

    var canFinishOnboarding: Bool { onboardingCompletion != .waitForLinux }
    private var onboardingCompletion: OnboardingCompletion {
        OnboardingCompletion(phase: environment.phase, isReplay: isReplayingWelcome)
    }

    @ObservationIgnored private var launched = false
    @ObservationIgnored private var onboardingHostnameDraft: String?
    @ObservationIgnored private var pendingOnboardingHostname: String?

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
        writePendingOnboardingHostname()
        sessions.startPendingSessions()
        ports.start()
        bridge.start()
        bridge.refreshNetwork()
        keepAlive.beginIfPossible()
    }

    func saveOnboardingHostname(_ rawName: String) {
        let hostname = Formatting.sanitizedHostname(rawName)
        guard hostname != environment.hostname else { return }
        UserDefaults.standard.set(hostname, forKey: "pocketbox.hostname")
        onboardingHostnameDraft = hostname
    }

    private func commitOnboardingHostname() {
        guard let hostname = onboardingHostnameDraft else { return }
        onboardingHostnameDraft = nil
        switch environment.phase {
        case .idle, .failed:
            // The next boot will read the saved name.
            pendingOnboardingHostname = nil
        case .unpacking, .booting:
            pendingOnboardingHostname = hostname
        case .running:
            pendingOnboardingHostname = hostname
            writePendingOnboardingHostname()
        }
    }

    private func writePendingOnboardingHostname() {
        guard let hostname = pendingOnboardingHostname else { return }
        pendingOnboardingHostname = nil
        do {
            try environment.applyHostname(hostname)
        } catch {
            showToast("Could not apply the machine name in Linux.",
                      symbol: "exclamationmark.triangle")
        }
    }

    func finishOnboarding(enableJournal: Bool, recipeID: String?, in scene: SceneState) {
        guard !hasCompletedOnboarding else { return }
        let completion = onboardingCompletion
        guard completion != .waitForLinux else { return }
        commitOnboardingHostname()
        if enableJournal {
            keepAlive.enableJournal()
            notifier.requestAuthorizationIfNeeded()
        }
        scene.tab = .terminal
        hasCompletedOnboarding = true
        guard completion == .finishWithSession else { return }

        if let recipeID, let recipe = recipes.recipe(recipeID) {
            run(recipe: recipe, in: scene) { [weak self, weak scene] in
                guard let self else { return }
                let scene = target(scene)
                guard sessions.session(scene?.selectedID) == nil else { return }
                newTab(in: scene)
            }
        } else {
            newTab(in: scene)
        }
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

    @ObservationIgnored private var pendingRecipeNotices: Set<String> = []

    func run(recipe: Recipe, in scene: SceneState? = nil, onDecline: (@MainActor () -> Void)? = nil) {
        guard environment.phase.isRunning else {
            showToast("Linux is still starting. Try again in a moment.", symbol: "hourglass")
            return
        }
        // App Review 5.1.2(i): say what the tool will share with its vendor, and get a yes first.
        let noticeKey = "recipe.dataNotice.accepted.\(recipe.id)"
        if !recipe.dataNotice.isEmpty, !UserDefaults.standard.bool(forKey: noticeKey) {
            guard pendingRecipeNotices.insert(recipe.id).inserted else {
                onDecline?()
                return
            }
            Task {
                defer { pendingRecipeNotices.remove(recipe.id) }
                guard await ask(title: "Before you install \(recipe.name)", message: recipe.dataNotice,
                                allowTitle: "Continue", denyTitle: "Cancel") else {
                    onDecline?()
                    return
                }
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
        if split {
            scene.showInSplit(session.id)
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
        let isWebURL = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        if isWebURL, Self.linkHost(url) == nil { return }
        let local = isWebURL && Self.isLocal(url)
        if !forceSafari, appearance.openLinksInApp, isWebURL,
           !local || Distribution.previewsLocalServersInApp, let scene = target(scene) {
            if local, scene.isWide, scene.tab == .terminal {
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

    nonisolated static func linkHost(_ url: URL) -> String? {
        guard var host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        return host.isEmpty ? nil : host
    }

    nonisolated static func isLocal(_ url: URL) -> Bool {
        guard let host = linkHost(url) else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }

        var ipv4 = in_addr()
        if inet_aton(host, &ipv4) == 1 {
            return isLocalIPv4(ipv4.s_addr.bigEndian)
        }

        var ipv6 = in6_addr()
        let address = host.prefix { $0 != "%" }
        guard inet_pton(AF_INET6, String(address), &ipv6) == 1 else { return false }
        return withUnsafeBytes(of: ipv6) { bytes in
            if bytes.prefix(15).allSatisfy({ $0 == 0 }), bytes[15] <= 1 { return true }
            if bytes[0] & 0xFE == 0xFC { return true }
            if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 { return true }
            if bytes.prefix(10).allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
                let mapped = bytes.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                return isLocalIPv4(mapped)
            }
            return false
        }
    }

    nonisolated private static func isLocalIPv4(_ address: UInt32) -> Bool {
        let first = address >> 24
        let second = (address >> 16) & 0xFF
        return address == 0 || first == 10 || first == 127
            || (first == 169 && second == 254)
            || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168)
    }

    func showToast(_ message: String, symbol: String = "info.circle", actionTitle: String? = nil,
                   color: Color? = nil, sessionID: UUID? = nil,
                   action: (@MainActor () -> Void)? = nil) {
        var styledMessage = AttributedString(message)
        if let color { styledMessage.swiftUI.foregroundColor = color }
        let toast = Toast(message: styledMessage, symbol: symbol, actionTitle: actionTitle,
                          sessionID: sessionID, action: action)
        setToast(toast)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(actionTitle == nil ? 3 : 7))
            if self?.toast?.id == toast.id { self?.setToast(nil) }
        }
    }

    private func setToast(_ toast: Toast?) {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy) { self.toast = toast }
    }

    private func showSessionToast(_ message: String, symbol: String, sessionID: UUID, color: Color? = nil) {
        showToast(message, symbol: symbol, actionTitle: "Show", color: color, sessionID: sessionID) { [weak self] in
            self?.reveal(sessionID: sessionID)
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

    func session(_ session: TerminalSession, finishedCommandAfter duration: TimeInterval, exitCode: Int?) {
        let delivery = alertDelivery(for: session)
        guard delivery != .visibleTerminal else { return }
        let failure = exitCode.flatMap { $0 == 0 ? nil : $0 }
        let result = failure.map { "failed (exit \($0))" } ?? "finished"
        let name = Notifier.sessionName(title: session.title, purpose: session.purpose)
        let message = "\(name) \(result) after \(Formatting.duration(duration))"
        if delivery == .toast {
            showSessionToast(message, symbol: failure == nil ? "checkmark.circle" : "xmark.circle",
                             sessionID: session.id, color: failure == nil ? nil : Self.failureTextColor)
        } else {
            notifier.post(title: failure == nil ? "Command finished" : "Command failed", body: message,
                          sessionID: session.id)
        }
    }

    private static let failureTextColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemRed : UIColor(red: 0.73, green: 0.13, blue: 0.16, alpha: 1)
    })

    func session(_ session: TerminalSession, postedNotification title: String, body: String) {
        notifier.post(title: title.isEmpty ? session.title : title, body: body, sessionID: session.id)
    }

    func sessionRangBell(_ session: TerminalSession) {
        let delivery = alertDelivery(for: session)
        if delivery == .visibleTerminal {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return
        }
        guard session.noteAttentionBell() else { return }
        let name = Notifier.sessionName(title: session.title, purpose: session.purpose)
        if delivery == .toast {
            showSessionToast("\(name) needs your attention", symbol: "bell.fill", sessionID: session.id)
        } else {
            notifier.post(title: name, body: "Needs your attention", sessionID: session.id)
        }
    }

    func sessionExited(_ session: TerminalSession) {}

    func sessionRequestsFontSizeChange(_ delta: Double) {
        appearance.adjustFontSize(by: delta)
        sessions.applyAppearance()
    }
}

enum UNUserNotificationCenterBadge {
    @MainActor static func clear() {
        UNUserNotificationCenter.current().setBadgeCount(0)
    }
}
