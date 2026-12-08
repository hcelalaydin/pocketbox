import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let model = model
        @Bindable var scene = scene
        Group {
            if model.hasCompletedOnboarding {
                MainTabs()
            } else {
                OnboardingView(machineName: model.environment.hostname)
            }
        }
        .overlay(alignment: .top) { ToastView() }
        .sheet(item: Binding(get: { scene.browserURL.map(IdentifiedURL.init) }, set: { scene.browserURL = $0?.url })) { item in
            SafariSheet(url: item.url)
                .ignoresSafeArea()
                .presentationSizing(.page)
        }
        .background {
            ConsentPresenter(scene: scene, request: model.isActive(scene) ? model.consentRequest : nil) { id in
                model.isActive(scene) && model.consentRequest?.id == id
            }
        }
        .onChange(of: colorScheme, initial: true) { _, scheme in
            if model.appearance.updateSystemAppearance(isDark: scheme == .dark) {
                model.sessions.applyAppearance()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { notification in
            if let window = notification.object as? UIWindow, scene.window === window {
                model.didBecomeKey(scene)
            }
        }
        .alert("Linux stopped unexpectedly last time",
               isPresented: Binding(get: { model.environment.lastCrashMessage != nil },
                                    set: { if !$0 { model.environment.lastCrashMessage = nil } })) {
            Button("Copy Details") { UIPasteboard.general.string = model.environment.lastCrashMessage }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your files are safe. If this keeps happening, run the Doctor recipe.\n\n\(model.environment.lastCrashMessage ?? "")")
        }
    }
}

/// Presents from the active window's topmost controller so a sheet can stay open.
private struct ConsentPresenter: UIViewRepresentable {
    let scene: SceneState
    let request: AppModel.ConsentRequest?
    let isCurrent: (UUID) -> Bool

    func makeUIView(context: Context) -> AnchorView {
        let anchor = AnchorView()
        anchor.scene = scene
        anchor.isOpaque = false
        anchor.isUserInteractionEnabled = false
        return anchor
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.show(request, isCurrent: isCurrent)
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: Void) {
        view.show(nil, isCurrent: { _ in false })
    }

    final class AnchorView: UIView {
        weak var scene: SceneState?
        private var requestID: UUID?
        private var presentationTask: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { scene?.window = window }
        }

        func show(_ request: AppModel.ConsentRequest?, isCurrent: @escaping (UUID) -> Bool) {
            guard requestID != request?.id else { return }
            requestID = request?.id
            presentationTask?.cancel()
            guard let request else { return }
            presentationTask = Task { [weak self] in
                var alert: UIAlertController?
                var hasAppeared = false
                defer {
                    if let alert, alert.presentingViewController != nil, !alert.isBeingDismissed {
                        alert.dismiss(animated: true)
                    }
                }
                while !Task.isCancelled, isCurrent(request.id), self != nil {
                    if let alert {
                        // UIKit does not call an action handler when a presenting sheet is dismissed.
                        let isAttached = alert.viewIfLoaded?.window != nil
                        if alert.presentingViewController == nil || (hasAppeared && !isAttached) {
                            request.reply(false)
                            return
                        }
                        hasAppeared = hasAppeared || isAttached
                    } else if let presenter = self?.presenter {
                        let controller = UIAlertController(title: request.title, message: request.message,
                                                           preferredStyle: .alert)
                        controller.addAction(UIAlertAction(title: request.allowTitle, style: .default) { _ in
                            request.reply(true)
                        })
                        controller.addAction(UIAlertAction(title: request.denyTitle, style: .cancel) { _ in
                            request.reply(false)
                        })
                        presenter.present(controller, animated: true)
                        if controller.presentingViewController != nil { alert = controller }
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }

        private var presenter: UIViewController? {
            guard window?.windowScene?.activationState == .foregroundActive,
                  var controller = window?.rootViewController else { return nil }
            while let presented = controller.presentedViewController {
                guard !presented.isBeingPresented, !presented.isBeingDismissed else { return nil }
                controller = presented
            }
            guard !(controller is UIAlertController), controller.viewIfLoaded?.window != nil,
                  controller.transitionCoordinator == nil else { return nil }
            return controller
        }
    }
}

/// Tab bar on iPhone, sidebar on iPad (sidebarAdaptable).
struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @State private var paletteAction: (@MainActor () -> Void)?

    var body: some View {
        @Bindable var scene = scene
        TabView(selection: $scene.tab) {
            Tab("Terminal", systemImage: "apple.terminal", value: AppModel.Tab.terminal) {
                TerminalScreen()
            }
            .badge(model.sessions.busyCount)
            Tab("Dashboard", systemImage: "gauge.with.dots.needle.33percent", value: AppModel.Tab.dashboard) {
                DashboardView()
            }
            .badge(model.ports.ports.count)
            Tab("Files", systemImage: "folder", value: AppModel.Tab.files) {
                FilesView()
            }
            Tab("Recipes", systemImage: "wand.and.stars", value: AppModel.Tab.recipes) {
                RecipesView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppModel.Tab.settings) {
                SettingsView()
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .sheet(isPresented: $scene.showPalette, onDismiss: runPaletteAction) {
            CommandPalette { action in
                guard paletteAction == nil else { return }
                paletteAction = action
                scene.showPalette = false
            }
        }
        .sheet(isPresented: $scene.showGuides) {
            NavigationStack {
                GuidesView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { scene.showGuides = false }
                        }
                    }
            }
        }
        .onChange(of: scene.tab) { _, tab in
            // The terminal keeps keyboard focus otherwise, and its key bar would float over other tabs.
            if tab != .terminal {
                for id in [scene.selectedID, scene.splitID].compactMap({ $0 }) {
                    if let view = model.sessions.session(id)?.terminalView, view.isFirstResponder {
                        _ = view.resignFirstResponder()
                    }
                }
            }
            model.updateVisibility()
        }
    }

    private func runPaletteAction() {
        let action = paletteAction
        paletteAction = nil
        action?()
    }
}

/// Small transient banner, optionally with one action ("Open").
struct ToastView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var pinnedToast: AppModel.Toast?
    @State private var voiceOverRunning = UIAccessibility.isVoiceOverRunning

    private var isActiveWindow: Bool {
        model.activeSceneID == nil || model.isActive(scene)
    }

    private var isPinnedSessionDismissed: Bool {
        guard let sessionID = pinnedToast?.sessionID else { return false }
        guard let session = model.sessions.session(sessionID) else { return true }
        return session.isVisible
    }

    private var activeToast: AppModel.Toast? {
        if let toast = model.toast { return toast }
        guard voiceOverRunning, isActiveWindow, let pinnedToast, !isPinnedSessionDismissed else { return nil }
        return pinnedToast
    }

    var body: some View {
        Group {
            if let toast = activeToast {
                toastContent(for: toast)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: .rect(cornerRadius: 24))
                    .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .onTapGesture { dismissToast() }
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(named: "Dismiss") { dismissToast() }
                    .accessibilityAction(.escape) { dismissToast() }
            }
        }
        .onChange(of: model.toast?.id, initial: true) { _, _ in
            guard let toast = model.toast else { return }
            if isActiveWindow {
                pinnedToast = Self.shouldPersistForVoiceOver(toast, voiceOverRunning: voiceOverRunning) ? toast : nil
                Self.postAnnouncement(for: toast)
            } else {
                pinnedToast = nil
            }
        }
        .onChange(of: isPinnedSessionDismissed) { _, dismissed in
            if dismissed { pinnedToast = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in
            voiceOverRunning = UIAccessibility.isVoiceOverRunning
            if voiceOverRunning {
                if let toast = model.toast, isActiveWindow,
                   Self.shouldPersistForVoiceOver(toast, voiceOverRunning: true) {
                    pinnedToast = toast
                }
            } else {
                pinnedToast = nil
            }
        }
    }

    @ViewBuilder
    private func toastContent(for toast: AppModel.Toast) -> some View {
        if Self.stacksVertically(for: dynamicTypeSize) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    symbolView(for: toast)
                    Text(toast.message)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAction(named: "Dismiss") { dismissToast() }
                }
                if hasActionControls(for: toast) {
                    HStack(spacing: 10) {
                        actionButton(for: toast)
                        voiceOverDismissButton(for: toast)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        } else {
            HStack(spacing: 10) {
                symbolView(for: toast)
                Text(toast.message)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(3)
                    .accessibilityAction(named: "Dismiss") { dismissToast() }
                Spacer(minLength: 4)
                actionButton(for: toast)
                voiceOverDismissButton(for: toast)
            }
        }
    }

    @ViewBuilder
    private func symbolView(for toast: AppModel.Toast) -> some View {
        let image = Image(systemName: toast.symbol)
            .accessibilityHidden(true)
        if let color = Self.symbolColor(for: toast) {
            image.foregroundStyle(color)
        } else {
            image.foregroundStyle(.tint)
        }
    }

    private func hasActionControls(for toast: AppModel.Toast) -> Bool {
        (toast.actionTitle != nil && toast.action != nil) || Self.shouldPersistForVoiceOver(toast, voiceOverRunning: voiceOverRunning)
    }

    @ViewBuilder
    private func actionButton(for toast: AppModel.Toast) -> some View {
        if let title = toast.actionTitle, let action = toast.action {
            Button {
                action()
                dismissToast()
            } label: {
                Text(title)
                    .foregroundStyle(AccentPalette.foreground)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 44, minHeight: 34)
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func voiceOverDismissButton(for toast: AppModel.Toast) -> some View {
        if Self.shouldPersistForVoiceOver(toast, voiceOverRunning: voiceOverRunning) {
            Button {
                dismissToast()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Dismiss")
        }
    }

    private func dismissToast() {
        withAnimation(reduceMotion ? nil : .snappy) {
            pinnedToast = nil
            model.toast = nil
        }
    }

    static func symbolColor(for toast: AppModel.Toast) -> Color? {
        toast.message.swiftUI.foregroundColor
    }

    /// Keeps actionable toasts on screen while VoiceOver is running so queued
    /// announcements cannot outlive the auto-dismiss timer.
    static func shouldPersistForVoiceOver(_ toast: AppModel.Toast, voiceOverRunning: Bool) -> Bool {
        voiceOverRunning && toast.actionTitle != nil && toast.action != nil
    }

    static func stacksVertically(for dynamicTypeSize: DynamicTypeSize) -> Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    static func announcementText(for toast: AppModel.Toast) -> String {
        let message = String(toast.message.characters)
        if let title = toast.actionTitle, !title.isEmpty {
            return "\(message). \(title) available."
        }
        return message
    }

    private static func postAnnouncement(for toast: AppModel.Toast) {
        let attributed = NSAttributedString(
            string: announcementText(for: toast),
            attributes: [.accessibilitySpeechAnnouncementPriority: UIAccessibilityPriority.low]
        )
        UIAccessibility.post(notification: .announcement, argument: attributed)
    }
}
