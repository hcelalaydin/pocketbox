import SwiftUI
import SwiftTerm
import UIKit

/// The row above the keyboard: the keys a phone keyboard hides, one tap away.
/// Long-press a key for its alternate (for example / gives \).
struct KeyBar: View {
    let session: TerminalSession
    let model: AppModel
    let isVisible: Bool
    @State private var ctrl = false
    @State private var alt = false
    @State private var showSnippets = false

    private struct Key: Identifiable {
        let label: String
        let alternate: String
        var id: String { label }

        init(_ label: String, alternate: String) {
            self.label = label
            self.alternate = alternate
        }
    }

    private let characters: [Key] = [
        Key("|", alternate: "&"), Key("/", alternate: "\\"), Key("-", alternate: "_"), Key("~", alternate: "`"),
        Key("$", alternate: "#"), Key("*", alternate: "%"), Key("\"", alternate: "'"), Key("{", alternate: "}"),
        Key("[", alternate: "]"), Key("(", alternate: ")"), Key("<", alternate: ">"), Key("=", alternate: "+"),
        Key(";", alternate: ":"), Key("!", alternate: "?"), Key("@", alternate: "^"),
    ]

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    keyButton("esc", accessibility: "Escape") { press("\u{1b}") }
                    keyButton("tab", symbol: "arrow.right.to.line", accessibility: "Tab") { press("\t") }
                    toggleButton("ctrl", isOn: ctrl, accessibility: "Control") {
                        session.terminalView.controlModifier.toggle()
                    }
                    toggleButton("alt", isOn: alt, accessibility: "Option") {
                        session.terminalView.metaModifier.toggle()
                    }
                    keyButton("↑", symbol: "arrow.up", accessibility: "Up arrow") { arrow(.up) }
                    keyButton("↓", symbol: "arrow.down", accessibility: "Down arrow") { arrow(.down) }
                    keyButton("←", symbol: "arrow.left", accessibility: "Left arrow") { arrow(.left) }
                    keyButton("→", symbol: "arrow.right", accessibility: "Right arrow") { arrow(.right) }
                    keyButton("^C", accessibility: "Interrupt, Control C") { tap(); session.interrupt() }
                    ForEach(characters) { alternateKey($0) }
                }
                .padding(.horizontal, 6)
            }
            Divider().frame(height: 26)
            HStack(spacing: 4) {
                iconButton("doc.on.clipboard", "Paste") { session.paste() }
                iconButton("bolt", "Snippets") { showSnippets = true }
                iconButton("keyboard.chevron.compact.down", "Hide keyboard") {
                    session.terminalView.dismissKeyboard()
                }
            }
            .padding(.trailing, 6)
        }
        .frame(height: 48)
        .background(.bar)
        .frame(height: isVisible ? 48 : 0)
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
        .sheet(isPresented: $showSnippets) {
            SnippetPicker(session: session, model: model)
                .presentationDetents([.medium, .large])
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
            output = Self.control(for: scalar) ?? text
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

    /// Ctrl + key: letters map to 0x01...0x1A, plus the usual punctuation.
    static func control(for scalar: Unicode.Scalar) -> String? {
        let value = scalar.value
        switch scalar {
        case "a"..."z": return String(UnicodeScalar(value - 96)!)
        case "A"..."Z": return String(UnicodeScalar(value - 64)!)
        case "[": return "\u{1b}"
        case "\\": return "\u{1c}"
        case "]": return "\u{1d}"
        case "^", "~": return "\u{1e}"
        case "_", "-", "/": return "\u{1f}"
        case "@", " ": return "\u{00}"
        default: return nil
        }
    }

    // MARK: Buttons

    private func alternateKey(_ key: Key) -> some View {
        keyCap(key.label, alternate: key.alternate)
            .overlay {
                AlternateKeyTouchTarget(primary: { press(key.label) }, alternate: { press(key.alternate) })
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(key.label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { press(key.label) }
            .accessibilityAction(named: Text("Type \(key.alternate)")) { press(key.alternate) }
    }

    private func keyButton(_ label: String, symbol: String? = nil, accessibility: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            keyCap(label, symbol: symbol)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility ?? label)
    }

    private func keyCap(_ label: String, symbol: String? = nil, alternate: String? = nil) -> some View {
        Group {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
            } else {
                Text(label).font(.system(size: 15, weight: .medium, design: .monospaced))
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .background(Color(uiColor: .secondarySystemFill), in: .rect(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            if let alternate {
                Text(alternate).font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private func toggleButton(_ label: String, isOn: Bool, accessibility: String,
                              action: @escaping () -> Void) -> some View {
        Button {
            tap()
            action()
            syncModifiers()
        } label: {
            Text(label)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .frame(minWidth: 44, minHeight: 44)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background(isOn ? Color.accentColor : Color(uiColor: .secondarySystemFill),
                            in: .rect(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
