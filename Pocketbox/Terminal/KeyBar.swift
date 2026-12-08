import SwiftUI
import SwiftTerm
import UIKit

/// The row above the keyboard: the keys a phone keyboard hides, one tap away.
/// Long-press a key for its alternate (for example / gives \).
struct KeyBar: View {
    let session: TerminalSession
    let model: AppModel
    let isVisible: Bool
    @Environment(TerminalSheets.self) private var terminalSheets
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .subheadline) private var scaledKeySize: CGFloat = 36
    @State private var ctrl = false
    @State private var alt = false

    private var keySize: CGFloat { min(60, max(44, scaledKeySize)) }
    private var theme: TerminalTheme { model.appearance.theme }
    private var barBackground: SwiftUI.Color { SwiftUI.Color(uiColor: TerminalTheme.uiColor(theme.background)) }
    private var keyForeground: SwiftUI.Color { SwiftUI.Color(uiColor: TerminalTheme.uiColor(theme.foreground)) }

    var body: some View {
        let layout = KeyBarLayout(codingAgentKeys: model.appearance.codingAgentKeys)
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(layout.keys, content: keyView)
                }
                .padding(.horizontal, 4)
            }
            Rectangle()
                .fill(keyForeground.opacity(0.25))
                .frame(width: 1, height: 26)
                .accessibilityHidden(true)
            actions
        }
        .frame(height: keySize + 4)
        .background(barBackground)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(height: isVisible ? keySize + 4 : 0)
        .clipped()
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .onAppear(perform: syncModifiers)
        .onReceive(NotificationCenter.default.publisher(for: .terminalViewControlModifierReset,
                                                        object: session.terminalView)) { _ in
            syncModifiers()
        }
        .onReceive(NotificationCenter.default.publisher(for: .terminalViewMetaModifierReset,
                                                        object: session.terminalView)) { _ in
            syncModifiers()
        }
    }

    private var actions: some View {
        HStack(spacing: sizeClass == .compact ? 0 : 4) {
            if sizeClass == .compact {
                Menu {
                    clipboardAndSnippetButtons(iconOnly: false)
                } label: {
                    actionIcon("ellipsis.circle")
                }
                .accessibilityLabel("Key Bar Actions")
            } else {
                clipboardAndSnippetButtons(iconOnly: true)
            }
            actionButton("keyboard.chevron.compact.down", "Hide keyboard", iconOnly: true) {
                session.terminalView.dismissKeyboard()
            }
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
    }

    @ViewBuilder
    private func clipboardAndSnippetButtons(iconOnly: Bool) -> some View {
        actionButton("doc.on.clipboard", "Paste", iconOnly: iconOnly) { session.paste() }
        actionButton("paperclip", "Attach Image", iconOnly: iconOnly) {
            terminalSheets.presented = .attachImage(session.id)
        }
        .disabled(!session.isAlive || session.status != .running)
        actionButton("bolt", "Snippets", iconOnly: iconOnly) {
            terminalSheets.presented = .snippets(session.id)
        }
    }

    // MARK: Sending

    private func syncModifiers() {
        ctrl = session.terminalView.controlModifier
        alt = session.terminalView.metaModifier
    }

    private func tap() {
        if model.appearance.hapticKeys { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6) }
    }

    private func press(_ text: String) {
        tap()
        let terminal = session.terminalView
        var output = text
        if terminal.controlModifier, let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 {
            output = KeyBarLayout.control(for: scalar) ?? text
            terminal.controlModifier = false
        }
        if terminal.metaModifier {
            output = "\u{1b}" + output
            terminal.metaModifier = false
        }
        session.send(text: output)
    }

    private func arrow(_ direction: TerminalSession.Arrow) {
        tap()
        session.sendArrow(direction)
    }

    // MARK: Buttons

    @ViewBuilder
    private func keyView(_ key: KeyBarLayout.Key) -> some View {
        switch key {
        case .control:
            toggleButton(key, isOn: ctrl) { session.terminalView.controlModifier.toggle() }
        case .option:
            toggleButton(key, isOn: alt) { session.terminalView.metaModifier.toggle() }
        case .up: keyButton(key) { arrow(.up) }
        case .down: keyButton(key) { arrow(.down) }
        case .left: keyButton(key) { arrow(.left) }
        case .right: keyButton(key) { arrow(.right) }
        case .character(let text, let alternate): alternateKey(key, text: text, alternate: alternate)
        case .escape, .tab:
            if let bytes = KeyBarLayout.bytes(for: key) {
                keyButton(key) { press(String(decoding: bytes, as: UTF8.self)) }
            }
        default:
            if let bytes = KeyBarLayout.bytes(for: key) {
                keyButton(key) {
                    tap()
                    let terminal = session.terminalView
                    terminal.controlModifier = false
                    terminal.metaModifier = false
                    syncModifiers()
                    terminal.send(bytes)
                }
            }
        }
    }

    private func alternateKey(_ key: KeyBarLayout.Key, text: String, alternate: String) -> some View {
        keyCap(key, alternate: alternate)
            .overlay {
                AlternateKeyTouchTarget(primary: { press(text) }, alternate: { press(alternate) })
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(key.label.spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { press(text) }
            .accessibilityAction(named: Text("Type \(alternate)")) { press(alternate) }
    }

    private func keyButton(_ key: KeyBarLayout.Key, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            keyCap(key)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key.label.spoken)
    }

    private func keyCap(_ key: KeyBarLayout.Key, alternate: String? = nil, isSelected: Bool = false) -> some View {
        let label = key.label
        return Group {
            if let symbol = label.symbol {
                Image(systemName: symbol).font(.subheadline.weight(.semibold))
            } else {
                Text(label.title).font(.subheadline.monospaced().weight(.medium))
            }
        }
        // Keep the cap visible at the edge without drawing a cropped label.
        .scrollTransition(.animated(.linear(duration: 0)).threshold(.visible(1)), axis: .horizontal) { content, phase in
            content.opacity(phase.isIdentity ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .frame(minWidth: keySize, minHeight: keySize)
        .foregroundStyle(isSelected ? barBackground : keyForeground)
        .background(isSelected ? SwiftUI.Color(uiColor: TerminalTheme.uiColor(theme.cursor)) : keyForeground.opacity(0.10),
                    in: .rect(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            if let alternate {
                Text(alternate).font(.caption2.monospaced())
                    .foregroundStyle(keyForeground.opacity(0.85))
                    .padding(4)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private func toggleButton(_ key: KeyBarLayout.Key, isOn: Bool,
                              action: @escaping () -> Void) -> some View {
        Button {
            tap()
            action()
            syncModifiers()
        } label: {
            keyCap(key, isSelected: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key.label.spoken)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func actionButton(_ symbol: String, _ title: String, iconOnly: Bool,
                              action: @escaping () -> Void) -> some View {
        Button {
            tap()
            action()
        } label: {
            if iconOnly {
                actionIcon(symbol)
            } else {
                Label(title, systemImage: symbol)
            }
        }
        .accessibilityLabel(title)
    }

    private func actionIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(keyForeground)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// Lets the scroll view's pan compete directly with the key's UIKit recognizers.
private struct AlternateKeyTouchTarget: UIViewRepresentable {
    let primary: () -> Void
    let alternate: () -> Void

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView()
        let tap = UITapGestureRecognizer(target: view, action: #selector(TouchView.didTap))
        let hold = KeyLongPress(target: view, action: #selector(TouchView.didHold(_:)))
        hold.minimumPressDuration = 0.35
        tap.require(toFail: hold)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(hold)
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {
        view.primary = primary
        view.alternate = alternate
    }

    final class TouchView: UIView {
        var primary: (() -> Void)?
        var alternate: (() -> Void)?

        @objc func didTap() { primary?() }

        @objc func didHold(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { alternate?() }
        }
    }

    private final class KeyLongPress: UILongPressGestureRecognizer {
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
            super.canPrevent(preventedGestureRecognizer) && !(preventedGestureRecognizer is UIPanGestureRecognizer)
        }
    }
}

/// Quick list of snippets from the key bar.
struct SnippetPicker: View {
    let session: TerminalSession
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let error = model.snippets.loadError ?? model.snippets.saveError {
                    Label(error, systemImage: "exclamationmark.triangle")
                }
                if model.snippets.snippets.isEmpty {
                    ContentUnavailableView("No Snippets", systemImage: "bolt",
                                           description: Text("Use Edit to add a saved command."))
                }
                ForEach(model.snippets.snippets) { snippet in
                    Button {
                        session.paste(snippet.command)
                        if snippet.runImmediately, !snippet.command.contains(where: \.isNewline) {
                            session.send(text: "\r")
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(snippet.title).foregroundStyle(.primary)
                            Text(snippet.command).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Snippets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink("Edit") {
                        SnippetsEditor()
                    }
                    .disabled(model.snippets.loadError != nil)
                }
            }
        }
    }
}
