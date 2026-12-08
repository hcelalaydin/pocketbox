import SwiftUI
import UIKit

/// Terminal tab: tab strip, one or two terminal panes (iPad), an optional live
/// preview of a dev server (iPad), and status cards over each terminal.
struct TerminalScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(TerminalSheets.self) private var terminalSheets
    @State private var pendingCloseID: UUID?

    private var focused: TerminalSession? { model.sessions.session(scene.focusedSessionID) }
    private var showsTabStrip: Bool {
        let count = model.sessions.sessions.count
        return count > 0 && (UIDevice.current.userInterfaceIdiom != .phone || count > 1)
    }

    var body: some View {
        let theme = model.appearance.theme
        let background = Color(uiColor: TerminalTheme.uiColor(theme.background))
        NavigationStack {
            VStack(spacing: 0) {
                if showsTabStrip {
                    TabStrip(onClose: requestClose)
                    Divider()
                }
                content
                if let focused {
                    KeyBar(session: focused, model: model,
                           isVisible: focused.hasKeyboardFocus
                               && !(model.hardwareKeyboardConnected && model.appearance.hideKeyBarWithKeyboard))
                        .id(focused.id)
                }
            }
            .background(background)
            .navigationTitle(focused?.title ?? "Terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbarBackground(background, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .toolbarColorScheme(theme.isDark ? .dark : .light, for: .navigationBar)
            .sheet(item: Binding(get: { scene.shareText.map(ShareItem.init) },
                                 set: { scene.shareText = $0?.text })) { item in
                ShareSheet(items: [item.text])
            }
            .confirmationDialog("Close running tab?", isPresented: Binding(
                get: { pendingCloseID != nil },
                set: { if !$0 { pendingCloseID = nil } }
            ), titleVisibility: .visible, presenting: pendingCloseID) { id in
                Button("Close Tab", role: .destructive) {
                    if let session = model.sessions.session(id) { model.close(session) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The running command will stop.")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.environment.phase {
        case .running:
            if let primary = model.sessions.session(scene.selectedID) {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        TerminalPane(session: primary, pane: .primary)
                        if scene.isWide, let split = model.sessions.session(scene.splitID) {
                            Divider()
                            TerminalPane(session: split, pane: .secondary)
                        }
                        if scene.isWide, let preview = scene.previewURL {
                            Divider()
                            PreviewPane(url: preview)
                                .frame(width: max(320, geometry.size.width * 0.42))
                        }
                    }
                }
            } else {
                EmptyTerminalView()
            }
        case .idle, .booting:
            BootingView(title: "Starting Linux", progress: nil, message: "This takes a moment.")
        case .unpacking(let progress, let message):
            BootingView(title: "Setting up Linux", progress: progress, message: message)
        case .failed(let message):
            ContentUnavailableView {
                Label("Linux could not start", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { model.environment.start() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { scene.showPalette = true } label: {
                Label("Command Palette", systemImage: "command")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if scene.isWide {
                if Distribution.previewsLocalServersInApp, !model.ports.ports.isEmpty {
                    Menu {
                        ForEach(model.ports.ports) { port in
                            Button("localhost:\(port.port)" + (port.hint.map { " (\($0))" } ?? "")) {
                                scene.previewURL = port.localURL
                            }
                        }
                        if scene.previewURL != nil {
                            Button("Hide Preview", role: .destructive) { scene.previewURL = nil }
                        }
                    } label: {
                        Label("Preview", systemImage: scene.previewURL == nil ? "rectangle.righthalf.inset.filled" : "rectangle.righthalf.inset.filled.arrow.right")
                    }
                }
                Button {
                    if scene.splitID == nil {
                        model.newTab(in: scene, split: true)
                    } else {
                        scene.splitID = nil
                        scene.focusedPane = .primary
                        model.updateVisibility()
                    }
                } label: {
                    Label(scene.splitID == nil ? "Split" : "Unsplit", systemImage: scene.splitID == nil ? "rectangle.split.2x1" : "rectangle")
                }
            }
            if let session = focused {
                Menu {
                    Section {
                        Button { model.newTab(directory: session.directory, in: scene) } label: {
                            Label("New Tab Here", systemImage: "plus.rectangle.on.folder")
                        }
                        if session.activity.isBusy || session.progress != nil, model.keepAlive.supportsContinuedProcessing {
                            Button { keepRunning(session) } label: {
                                Label("Keep Running in Background", systemImage: "clock.arrow.circlepath")
                            }
                        }
                        Button { session.interrupt() } label: { Label("Interrupt (Ctrl-C)", systemImage: "stop.circle") }
                        if !session.isAlive {
                            Button { session.restart() } label: { Label("Restart Shell", systemImage: "arrow.clockwise") }
                        }
                    }
                    Section {
                        Button { model.sessionRequestsFontSizeChange(1) } label: { Label("Bigger Text", systemImage: "textformat.size.larger") }
                        Button { model.sessionRequestsFontSizeChange(-1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
                    }
                    Section {
                        Button { terminalSheets.presented = .findInOutput(session.id) } label: {
                            Label("Find in Output", systemImage: "magnifyingglass")
                        }
                        Button { scene.shareText = session.transcript() } label: {
                            Label("Share Output", systemImage: "square.and.arrow.up")
                        }
                        if let dir = session.directory, model.environment.hostURL(forGuestPath: dir) != nil {
                            Button {
                                scene.filesPath = dir
                                scene.tab = .files
                            } label: { Label("Show in Files", systemImage: "folder") }
                        }
                    }
                    Section {
                        Button(role: .destructive) { requestClose(session) } label: {
                            Label("Close Tab", systemImage: "xmark")
                        }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
            Button { model.newTab(in: scene) } label: { Label("New Tab", systemImage: "plus") }
        }
    }

    private func requestClose(_ session: TerminalSession) {
        if session.needsCloseConfirmation {
            pendingCloseID = session.id
        } else {
            model.close(session)
        }
    }

    private func keepRunning(_ session: TerminalSession) {
        let error = model.keepAlive.requestContinuedProcessing(
            title: session.purpose == "Shell" ? "Running in Pocketbox" : session.purpose,
            subtitle: session.title
        ) { [weak session] in
            guard let session else { return (nil, true) }
            let done = !session.isAlive || (!session.activity.isBusy && session.progress == nil)
            return (session.progress?.fraction, done)
        }
        if let error {
            model.showToast(error, symbol: "exclamationmark.triangle")
        } else {
            model.showToast("iOS will keep this running and show progress.", symbol: "clock.arrow.circlepath")
        }
    }
}

/// One terminal plus its status cards. In a split, the focused pane is outlined.
struct TerminalPane: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    let session: TerminalSession
    let pane: SceneState.Pane

    var body: some View {
        let split = scene.isWide && scene.splitID != nil
        let isFocused = !split || scene.focusedPane == pane
        VStack(spacing: 0) {
            if split {
                HStack(spacing: 6) {
                    Circle().fill(isFocused ? Color.accentColor : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                    Text(session.title).font(.caption.weight(isFocused ? .semibold : .regular)).lineLimit(1)
                    Spacer()
                    if pane == .secondary {
                        Button {
                            scene.splitID = nil
                            scene.focusedPane = .primary
                            model.updateVisibility()
                        } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Close split pane")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(.bar)
                .contentShape(.rect)
                .onTapGesture { scene.focusedPane = pane }
            }
            TerminalHostView(session: session, model: model,
                             focus: isFocused && scene.tab == .terminal, reclaimToken: scene.reclaimToken)
                .id(session.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { StatusCards(session: session) }
        }
        .overlay {
            if split && isFocused {
                let outline = Color(uiColor: TerminalTheme.uiColor(model.appearance.theme.focusOutline))
                Rectangle().strokeBorder(outline, lineWidth: 1.5).allowsHitTesting(false)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { if split { scene.focusedPane = pane } })
    }
}

extension TerminalTheme {
    var focusOutline: UInt32 { isDark ? AccentPalette.darkAccent : AccentPalette.lightAccent }
}

private struct ShareItem: Identifiable {
    let text: String
    var id: Int { text.hashValue }
}

/// Horizontal list of tabs with busy/exited indicators.
struct TabStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onClose: (TerminalSession) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(model.sessions.sessions.enumerated()), id: \.element.id) { index, session in
                        TabChip(session: session, index: index, onClose: onClose)
                            .id(session.id)
                    }
                }
                .padding(.horizontal, 8)
            }
            .onChange(of: scene.focusedSessionID, initial: true) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .easeInOut) { proxy.scrollTo(id) }
            }
        }
        .background(.bar)
    }
}

struct TabChip: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @ScaledMetric(relativeTo: .footnote) private var titleWidth: CGFloat = 150
    let session: TerminalSession
    let index: Int
    let onClose: (TerminalSession) -> Void

    var body: some View {
        let focused = scene.focusedSessionID == session.id
        let displayed = scene.displayedSessionIDs.contains(session.id)
        let closeInset: CGFloat = focused ? 12 : 0
        let fill = focused ? Color.accentColor.opacity(0.18)
            : displayed ? Color.accentColor.opacity(0.08) : Color(uiColor: .secondarySystemFill)
        HStack(spacing: 0) {
            Button { scene.show(session.id) } label: {
                HStack(spacing: 6) {
                    indicator.accessibilityHidden(true)
                    Text(session.title)
                        .font(.footnote.weight(focused ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: titleWidth - closeInset)
                }
                .padding(.leading, 10)
                .padding(.trailing, focused ? 2 : 10)
                .padding(.vertical, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tab \(index + 1), \(session.title)")
            .accessibilityValue(Text(accessibilityStatus))
            .accessibilityAddTraits(focused ? .isSelected : [])
            .accessibilityAction(named: Text("Close Tab")) { onClose(session) }
            if focused {
                Button { onClose(session) } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .padding(.trailing, closeInset)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close \(session.title)")
            }
        }
        .background {
            Capsule()
                .fill(fill)
                .overlay {
                    if focused {
                        Capsule().strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1)
                    }
                }
                .padding(.vertical, 6)
                .padding(.trailing, closeInset)
                .allowsHitTesting(false)
        }
        .contextMenu {
            if scene.isWide {
                Button {
                    if model.sessions.session(scene.selectedID) == nil || scene.selectedID == session.id {
                        guard let otherID = model.sessions.id(after: session.id, step: 1), otherID != session.id else { return }
                        scene.selectedID = otherID
                    }
                    scene.splitID = session.id
                    scene.focusedPane = .secondary
                    model.updateVisibility()
                } label: { Label("Show in Split Pane", systemImage: "rectangle.split.2x1") }
                    .disabled(model.sessions.sessions.count < 2)
            }
            if supportsMultipleWindows {
                Button { openWindow(value: session.id) } label: { Label("Open in New Window", systemImage: "macwindow.badge.plus") }
            }
            Button { session.restart() } label: { Label("Restart", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { onClose(session) } label: { Label("Close", systemImage: "xmark") }
        }
    }

    private var accessibilityStatus: String {
        var status: [String] = []
        if session.needsAttention { status.append("Needs your attention") }
        if session.hasUnseenFailure { status.append("Command failed") }
        if session.activity.isBusy || session.progress != nil { status.append("Running") }
        return status.joined(separator: ", ")
    }

    @ViewBuilder
    private var indicator: some View {
        if session.needsAttention || session.hasUnseenFailure {
            HStack(spacing: 4) {
                if session.needsAttention {
                    Image(systemName: "bell.fill")
                        .font(.caption)
                        .foregroundStyle(colorScheme == .dark ? .orange : Color(red: 0.65, green: 0.33, blue: 0.04))
                }
                if session.hasUnseenFailure {
                    Circle().fill(.red).frame(width: 7, height: 7)
                }
            }
        } else {
            switch session.status {
            case .exited, .failed:
                Circle().fill(Color.red.opacity(0.8)).frame(width: 7, height: 7)
            default:
                if session.activity.isBusy || session.progress != nil {
                    ProgressView().controlSize(.mini)
                } else if session.hasUnseenOutput {
                    Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                } else {
                    Circle().fill(Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                }
            }
        }
    }
}

struct StatusCards: View {
    @Environment(AppModel.self) private var model
    let session: TerminalSession

    var body: some View {
        VStack(spacing: 8) {
            if let progress = session.progress, !session.isProgressCardDismissed {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if let fraction = progress.fraction {
                            ProgressView(value: fraction).tint(progress.isError ? .red : .accentColor)
                            Text(fraction, format: .percent.precision(.fractionLength(0)))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                            Text("Working").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(session.purpose) progress")
                    dismissButton("Dismiss progress") { session.isProgressCardDismissed = true }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
            if case .exited(let code) = session.status, !session.isStatusCardDismissed {
                HStack {
                    Image(systemName: code == 0 ? "checkmark.circle" : "xmark.octagon")
                        .foregroundStyle(code == 0 ? .green : .red)
                    Text(code == 0 ? "Shell ended" : "Shell ended with code \(code)")
                        .font(.subheadline)
                    Spacer()
                    Button("Restart") { session.restart() }.buttonStyle(.borderedProminent).controlSize(.small)
                    Button("Close") { model.close(session) }.buttonStyle(.bordered).controlSize(.small)
                    dismissButton("Dismiss shell status") { session.isStatusCardDismissed = true }
                }
                .padding(10)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
            if case .failed(let message) = session.status, !session.isStatusCardDismissed {
                HStack {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(message).font(.footnote).lineLimit(3)
                    Spacer()
                    Button("Retry") { session.restart() }.buttonStyle(.borderedProminent).controlSize(.small)
                    dismissButton("Dismiss shell status") { session.isStatusCardDismissed = true }
                }
                .padding(10)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .animation(.snappy, value: session.progress)
    }

    private func dismissButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(label)
    }
}

struct BootingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let progress: Double?
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "shippingbox")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse, isActive: !reduceMotion)
            Text(title).font(.title3.weight(.semibold))
            if let progress {
                ProgressView(value: progress).frame(maxWidth: 260)
            } else {
                ProgressView()
            }
            Text(message).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }
}

extension AppModel {
    func sessionPinchedFontSize(by delta: Double) {
        let previousSize = appearance.fontSize
        sessionRequestsFontSizeChange(delta)
        if appearance.fontSize != previousSize {
            showToast("Terminal text \(appearance.fontSize.formatted()) pt", symbol: "textformat.size")
        }
    }
}

struct EmptyTerminalView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene

    var body: some View {
        ContentUnavailableView {
            Label("No open tabs", systemImage: "apple.terminal")
        } description: {
            Text("Open a shell, or run a recipe to set something up.")
        } actions: {
            Button("New Tab") { model.newTab(in: scene) }.buttonStyle(.borderedProminent)
            Button("Browse Recipes") { scene.tab = .recipes }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
