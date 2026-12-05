import SwiftUI
import UIKit

/// Terminal tab: tab strip, the terminal, and status cards on top of it.
struct TerminalScreen: View {
    @Environment(AppModel.self) private var model
    @State private var shareText: String?
    @State private var renaming: TerminalSession?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabStrip()
                Divider()
                content
            }
            .background(model.appearance.theme.backgroundColor)
            .navigationTitle(model.sessions.selected?.title ?? "Terminal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: Binding(get: { shareText.map(ShareItem.init) }, set: { shareText = $0?.text })) { item in
                ShareSheet(items: [item.text])
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.environment.phase {
        case .running:
            if let session = model.sessions.selected {
                ZStack(alignment: .top) {
                    TerminalHostView(session: session, model: model)
                        .id(session.id)
                        .ignoresSafeArea(.container, edges: .bottom)
                    StatusCards(session: session)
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
            Button { model.showPalette = true } label: {
                Label("Command Palette", systemImage: "command")
            }
            .keyboardShortcut("k", modifiers: .command)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let session = model.sessions.selected {
                Menu {
                    Section {
                        Button { model.newTab(directory: session.directory) } label: {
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
                        Button { shareText = session.transcript() } label: { Label("Share Output", systemImage: "square.and.arrow.up") }
                        if let dir = session.directory, model.environment.hostURL(forGuestPath: dir) != nil {
                            Button {
                                model.filesPath = dir
                                model.tab = .files
                            } label: { Label("Show in Files", systemImage: "folder") }
                        }
                    }
                    Section {
                        Button(role: .destructive) { model.sessions.close(session) } label: {
                            Label("Close Tab", systemImage: "xmark")
                        }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
            Button { model.newTab() } label: { Label("New Tab", systemImage: "plus") }
                .keyboardShortcut("t", modifiers: .command)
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

private struct ShareItem: Identifiable {
    let text: String
    var id: Int { text.hashValue }
}

/// Horizontal list of tabs with busy/exited indicators.
struct TabStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(model.sessions.sessions.enumerated()), id: \.element.id) { index, session in
                        TabChip(session: session, index: index)
                            .id(session.id)
                    }
                    Button { model.newTab() } label: {
                        Image(systemName: "plus")
                            .font(.footnote.weight(.semibold))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New tab")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .onChange(of: model.sessions.selectedID) { _, id in
                withAnimation { proxy.scrollTo(id) }
            }
        }
        .background(.bar)
        .background(hiddenShortcuts)
    }

    /// ⌘1...⌘9 and ⌘⇧[ / ⌘⇧] for hardware keyboards.
    private var hiddenShortcuts: some View {
        ZStack {
            ForEach(1..<10) { number in
                Button("") { model.sessions.select(index: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
            }
            Button("") { model.sessions.selectNext(-1) }.keyboardShortcut("[", modifiers: [.command, .shift])
            Button("") { model.sessions.selectNext(1) }.keyboardShortcut("]", modifiers: [.command, .shift])
            Button("") { if let s = model.sessions.selected { model.sessions.close(s) } }
                .keyboardShortcut("w", modifiers: .command)
            Button("") { model.sessionRequestsFontSizeChange(1) }.keyboardShortcut("+", modifiers: .command)
            Button("") { model.sessionRequestsFontSizeChange(-1) }.keyboardShortcut("-", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

struct TabChip: View {
    @Environment(AppModel.self) private var model
    let session: TerminalSession
    let index: Int

    var body: some View {
        let selected = model.sessions.selectedID == session.id
        HStack(spacing: 6) {
            indicator
            Text(session.title)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: 150)
            if selected {
                Button { model.sessions.close(session) } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close \(session.title)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(selected ? Color.accentColor.opacity(0.18) : Color(uiColor: .secondarySystemFill), in: .capsule)
        .overlay(Capsule().strokeBorder(selected ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1))
        .contentShape(.capsule)
        .onTapGesture { model.sessions.selectedID = session.id }
        .contextMenu {
            Button { session.restart() } label: { Label("Restart", systemImage: "arrow.clockwise") }
            Button(role: .destructive) { model.sessions.close(session) } label: { Label("Close", systemImage: "xmark") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tab \(index + 1), \(session.title)\(session.activity.isBusy ? ", running" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var indicator: some View {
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

/// Cards over the terminal: recipe progress, exited shell, pending link.
struct StatusCards: View {
    @Environment(AppModel.self) private var model
    let session: TerminalSession

    var body: some View {
        VStack(spacing: 8) {
            if let progress = session.progress {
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
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(session.purpose) progress")
            }
            if case .exited(let code) = session.status {
                HStack {
                    Image(systemName: code == 0 ? "checkmark.circle" : "xmark.octagon")
                        .foregroundStyle(code == 0 ? .green : .red)
                    Text(code == 0 ? "Shell ended" : "Shell ended with code \(code)")
                        .font(.subheadline)
                    Spacer()
                    Button("Restart") { session.restart() }.buttonStyle(.borderedProminent).controlSize(.small)
                    Button("Close") { model.sessions.close(session) }.buttonStyle(.bordered).controlSize(.small)
                }
                .padding(10)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
            if case .failed(let message) = session.status {
                HStack {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(message).font(.footnote).lineLimit(3)
                    Spacer()
                    Button("Retry") { session.restart() }.buttonStyle(.borderedProminent).controlSize(.small)
                }
                .padding(10)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .animation(.snappy, value: session.progress)
    }
}

struct BootingView: View {
    let title: String
    let progress: Double?
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "shippingbox")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse)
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

struct EmptyTerminalView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No open tabs", systemImage: "apple.terminal")
        } description: {
            Text("Open a shell, or run a recipe to set something up.")
        } actions: {
            Button("New Tab") { model.newTab() }.buttonStyle(.borderedProminent)
            Button("Browse Recipes") { model.tab = .recipes }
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
