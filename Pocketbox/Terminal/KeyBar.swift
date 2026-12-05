import SwiftUI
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
        let id: String
        let label: String
        let symbol: String?
        let send: String
        let alternate: String?

        init(_ label: String, symbol: String? = nil, send: String? = nil, alternate: String? = nil) {
            id = label
            self.label = label
            self.symbol = symbol
            self.send = send ?? label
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
                    toggleButton("ctrl", isOn: $ctrl, accessibility: "Control")
                    toggleButton("alt", isOn: $alt, accessibility: "Option")
                    keyButton("↑", symbol: "arrow.up", accessibility: "Up arrow") { arrow("A") }
                    keyButton("↓", symbol: "arrow.down", accessibility: "Down arrow") { arrow("B") }
                    keyButton("←", symbol: "arrow.left", accessibility: "Left arrow") { arrow("D") }
                    keyButton("→", symbol: "arrow.right", accessibility: "Right arrow") { arrow("C") }
                    keyButton("^C", accessibility: "Interrupt, Control C") { tap(); session.interrupt() }
                    ForEach(characters) { key in
                        keyButton(key.label) { press(key.send) }
                            .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                                if let alternate = key.alternate { press(alternate) }
                            })
                            .accessibilityHint(key.alternate.map { "Long press for \($0)" } ?? "")
                    }
                }
                .padding(.horizontal, 6)
            }
            Divider().frame(height: 26)
            HStack(spacing: 4) {
                iconButton("doc.on.clipboard", "Paste") { session.paste() }
                iconButton("bolt", "Snippets") { showSnippets = true }
                iconButton("keyboard.chevron.compact.down", "Hide keyboard") {
                    _ = session.terminalView.resignFirstResponder()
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
        .onChange(of: ctrl) { _, on in session.terminalView.controlModifier = on }
        .task(id: ctrl) {
            // A key typed on the software keyboard consumes SwiftTerm's Ctrl; mirror that here.
            while ctrl, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if !session.terminalView.controlModifier { ctrl = false }
            }
        }
        .sheet(isPresented: $showSnippets) {
            SnippetPicker(session: session, model: model)
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: Sending

    private func tap() {
        if model.appearance.hapticKeys { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6) }
    }

    private func press(_ text: String) {
        tap()
        var output = text
        if ctrl, let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 {
            output = Self.control(for: scalar) ?? text
            ctrl = false
        }
        if alt {
            output = "\u{1b}" + output
            alt = false
        }
        session.send(text: output)
    }

    private func arrow(_ direction: Character) {
        tap()
        if alt {
            // Option + left/right moves by word in most shells.
            alt = false
            session.send(text: direction == "D" ? "\u{1b}b" : direction == "C" ? "\u{1b}f" : "")
            return
        }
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

    private func keyButton(_ label: String, symbol: String? = nil, accessibility: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                } else {
                    Text(label).font(.system(size: 15, weight: .medium, design: .monospaced))
                }
            }
            .frame(minWidth: 34, minHeight: 34)
            .padding(.horizontal, 4)
            .background(Color(uiColor: .secondarySystemFill), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility ?? label)
    }

    private func toggleButton(_ label: String, isOn: Binding<Bool>, accessibility: String) -> some View {
        Button {
            tap()
            isOn.wrappedValue.toggle()
        } label: {
            Text(label)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .frame(minWidth: 40, minHeight: 34)
                .foregroundStyle(isOn.wrappedValue ? Color.white : Color.primary)
                .background(isOn.wrappedValue ? Color.accentColor : Color(uiColor: .secondarySystemFill),
                            in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 36, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Quick list of snippets from the key bar.
struct SnippetPicker: View {
    let session: TerminalSession
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.snippets.snippets) { snippet in
                Button {
                    session.send(text: snippet.command + (snippet.runImmediately ? "\r" : ""))
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snippet.title).foregroundStyle(.primary)
                        Text(snippet.command).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Snippets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    NavigationLink("Edit") { SnippetsEditor() }
                }
            }
        }
    }
}
