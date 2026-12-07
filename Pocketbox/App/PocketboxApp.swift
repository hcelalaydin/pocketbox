import SwiftUI

@main
struct PocketboxApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        // A value-based window group: on iPad, "Open in New Window" passes the
        // terminal tab to show. The first window opens with nil.
        WindowGroup(for: UUID.self) { $sessionID in
            WindowRoot(initialSessionID: sessionID)
                .environment(model)
                .tint(Color.accentColor)
                .task { model.launch() }
                .onChange(of: model.environment.phase) { _, phase in
                    if phase.isRunning { model.linuxDidStart() }
                }
        }
        .commands { PocketboxCommands(model: model) }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: model.appDidEnterBackground()
            case .active: model.appDidBecomeActive()
            default: break
            }
        }
    }
}

/// One window: owns its SceneState and registers it with the app.
struct WindowRoot: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var sizeClass
    let initialSessionID: UUID?
    @State private var scene = SceneState()

    var body: some View {
        RootView()
            .environment(scene)
            .focusedSceneValue(\.sceneState, scene)
            .onAppear {
                if let initialSessionID, model.sessions.session(initialSessionID) != nil {
                    scene.selectedID = initialSessionID
                }
                scene.isWide = sizeClass == .regular
                model.register(scene, phase: phase)
            }
            .onDisappear { model.unregister(scene) }
            .onChange(of: phase) { _, phase in
                model.setPhase(phase, for: scene)
            }
            .onChange(of: sizeClass) { _, size in
                scene.isWide = size == .regular
                model.updateVisibility()
            }
            .onChange(of: scene.visibleSessionIDs) { _, _ in model.updateVisibility() }
    }
}

/// Menu bar (iPad) and keyboard shortcuts. Actions go to the focused window.
struct PocketboxCommands: Commands {
    let model: AppModel
    @FocusedValue(\.sceneState) private var scene

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") { model.newTab(in: scene) }
                .keyboardShortcut("t", modifiers: .command)
            Button("Split Pane") { model.newTab(in: scene, split: true) }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(scene?.isWide != true)
            Button("Close Split Pane") {
                scene?.splitID = nil
                scene?.focusedPane = .primary
                model.updateVisibility()
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(scene?.splitID == nil)
            Button("Close Tab") {
                if let session = model.sessions.session(scene?.focusedSessionID) { model.close(session) }
            }
            .keyboardShortcut("w", modifiers: .command)
        }
        CommandMenu("Terminal") {
            Button("Command Palette") { scene?.showPalette = true }
                .keyboardShortcut("k", modifiers: .command)
            Button("Send Escape") { model.sessions.session(scene?.focusedSessionID)?.send(text: "\u{1b}") }
                .keyboardShortcut(".", modifiers: .command)
            Button("Interrupt (Ctrl-C)") { model.sessions.session(scene?.focusedSessionID)?.interrupt() }
            Button("Clear Screen") { model.sessions.session(scene?.focusedSessionID)?.clearScreen() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Divider()
            Button("Next Tab") { select(step: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { select(step: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("Switch Pane") {
                guard let scene, scene.splitID != nil else { return }
                scene.focusedPane = scene.focusedPane == .primary ? .secondary : .primary
            }
            .keyboardShortcut("`", modifiers: .command)
            ForEach(1..<10) { number in
                Button("Tab \(number)") {
                    if let id = model.sessions.id(at: number - 1) { scene?.show(id) }
                }
                .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
            }
            Divider()
            Button("Bigger Text") { model.sessionRequestsFontSizeChange(1) }
                .keyboardShortcut("+", modifiers: .command)
            Button("Smaller Text") { model.sessionRequestsFontSizeChange(-1) }
                .keyboardShortcut("-", modifiers: .command)
            Divider()
            Button("Guides") { scene?.showGuides = true }
                .disabled(scene == nil || !model.hasCompletedOnboarding)
        }
        CommandMenu("Go") {
            Button("Terminal") { scene?.tab = .terminal }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Dashboard") { scene?.tab = .dashboard }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("Files") { scene?.tab = .files }.keyboardShortcut("3", modifiers: [.command, .option])
            Button("Recipes") { scene?.tab = .recipes }.keyboardShortcut("4", modifiers: [.command, .option])
            Button("Settings") { scene?.tab = .settings }.keyboardShortcut(",", modifiers: .command)
        }
    }

    private func select(step: Int) {
        guard let scene, let id = model.sessions.id(after: scene.focusedSessionID, step: step) else { return }
        scene.show(id)
    }
}
