import SwiftUI

/// First run: under a minute from install to a working shell. Linux unpacks
/// in the background while the user answers three short questions.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @State private var step = 0
    @State private var starter: Starter = .claude
    @State private var machineName = "pocketbox"

    enum Starter: String, CaseIterable, Identifiable {
        case claude, codex, node, python, bare
        var id: String { rawValue }
        var title: String {
            switch self {
            case .claude: "AI coding with Claude Code"
            case .codex: "AI coding with Codex"
            case .node: "Web development (Node + Vite)"
            case .python: "Python"
            case .bare: "Just Linux"
            }
        }
        var detail: String {
            switch self {
            case .claude: "Installs Claude Code from its official repository. Sign in with your own Claude account."
            case .codex: "Installs OpenAI's Codex CLI. Sign in with your own account."
            case .node: "Node.js, npm and a ready-to-run React starter."
            case .python: "Python 3, pip, a virtual environment and a FastAPI starter."
            case .bare: "A clean Alpine Linux shell. Install what you like later."
            }
        }
        var symbol: String {
            switch self {
            case .claude: "sparkles"
            case .codex: "brain"
            case .node: "globe"
            case .python: "chevron.left.forwardslash.chevron.right"
            case .bare: "terminal"
            }
        }
        var recipeID: String? {
            switch self {
            case .claude: "claude-code"
            case .codex: "codex"
            case .node: "node"
            case .python: "python"
            case .bare: nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $step) {
                welcome.tag(0)
                starterPicker.tag(1)
                naming.tag(2)
                background.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(.snappy, value: step)
            setupStatus
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    // MARK: Pages

    private var welcome: some View {
        page(symbol: "shippingbox.fill", title: "Linux in your pocket",
             text: "Pocketbox runs a real Alpine Linux system inside this app. Install AI coding tools, write code, run servers and open them in Safari. Everything stays on this device.") {
            VStack(alignment: .leading, spacing: 14) {
                bullet("lock.shield", "Sandboxed: Linux cannot see anything outside the app.")
                bullet("folder", "Your projects show up in the Files app.")
                bullet("safari", "Dev servers open in Safari at localhost.")
                bullet("wifi.slash", "Works offline. Downloads only happen when you install something.")
            }
            primary("Get Started") { step = 1 }
        }
    }

    private var starterPicker: some View {
        page(symbol: "wand.and.stars", title: "What do you want to do first?",
             text: "Pocketbox sets it up for you in the first tab. You can run any of these later from Recipes.") {
            VStack(spacing: 10) {
                ForEach(Starter.allCases) { option in
                    Button { starter = option } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.symbol).font(.title3).frame(width: 30).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Text(option.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: starter == option ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(starter == option ? Color.accentColor : .secondary)
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(starter == option ? Color.accentColor : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(starter == option ? .isSelected : [])
                }
            }
            primary("Continue") { step = 2 }
        }
    }

    private var naming: some View {
        page(symbol: "character.cursor.ibeam", title: "Name your machine",
             text: "Shown in your prompt, like `\(Formatting.sanitizedHostname(machineName)):~#`. You are the administrator (root) of this Linux.") {
            TextField("Machine name", text: $machineName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
            primary("Continue") {
                UserDefaults.standard.set(Formatting.sanitizedHostname(machineName), forKey: "pocketbox.hostname")
                step = 3
            }
        }
    }

    private var background: some View {
        page(symbol: "moon.stars.fill", title: "Keep working in the background?",
             text: "iOS pauses apps soon after you leave them, which also pauses Linux. Turning on the Session Journal lets long installs and dev servers keep running while you use Safari or other apps.") {
            VStack(alignment: .leading, spacing: 12) {
                bullet("map", "The journal records roughly where and when your sessions ran. It stays on this device.")
                bullet("battery.75percent", "Uses low-accuracy location, so the battery cost is small.")
                bullet("checkmark.circle", "Optional. Everything else works the same without it, and you can change it in Settings.")
            }
            HStack(spacing: 12) {
                Button {
                    finish(enableJournal: false)
                } label: {
                    Text("Not Now").frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                Button {
                    finish(enableJournal: true)
                } label: {
                    Text("Turn On Journal").frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
    }

    // MARK: Status

    @ViewBuilder
    private var setupStatus: some View {
        HStack(spacing: 10) {
            switch model.environment.phase {
            case .unpacking(let progress, _):
                ProgressView(value: progress).frame(width: 80)
                Text("Unpacking Linux in the background").font(.caption).foregroundStyle(.secondary)
            case .booting, .idle:
                ProgressView().controlSize(.small)
                Text("Starting Linux").font(.caption).foregroundStyle(.secondary)
            case .running:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Linux is ready").font(.caption).foregroundStyle(.secondary)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.bar)
    }

    // MARK: Building blocks

    private func page<Content: View>(symbol: String, title: String, text: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: symbol)
                    .font(.system(size: 46, weight: .regular))
                    .foregroundStyle(.tint)
                    .padding(.top, 40)
                Text(title).font(.largeTitle.weight(.bold))
                Text(.init(text)).font(.body).foregroundStyle(.secondary)
                content()
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }

    private func bullet(_ symbol: String, _ text: String) -> some View {
        Label { Text(text).font(.callout) } icon: { Image(systemName: symbol).foregroundStyle(.tint) }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.top, 8)
    }

    private func finish(enableJournal: Bool) {
        if enableJournal { model.keepAlive.enableJournal() }
        model.hasCompletedOnboarding = true
        scene.tab = .terminal
        let recipeID = starter.recipeID
        Task {
            // Wait for Linux, then open the first tab with the chosen recipe running.
            while !model.environment.phase.isRunning {
                if case .failed = model.environment.phase { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if let recipeID, let recipe = model.recipes.recipe(recipeID) {
                model.run(recipe: recipe, in: scene)
            } else {
                model.newTab(in: scene)
            }
        }
    }
}
