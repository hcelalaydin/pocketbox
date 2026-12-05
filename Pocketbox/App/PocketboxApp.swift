import SwiftUI

@main
struct PocketboxApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Color.accentColor)
                .task { model.launch() }
                .onChange(of: model.environment.phase) { _, phase in
                    if phase.isRunning { model.linuxDidStart() }
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background: model.sceneDidEnterBackground()
                    case .active: model.sceneDidBecomeActive()
                    default: break
                    }
                }
        }
    }
}
