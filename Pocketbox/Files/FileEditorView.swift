import SwiftUI
import UIKit

/// A plain-text editor for code and config files, with monospaced text and
/// no autocorrection. Saves atomically; warns before discarding changes.
struct FileEditorView: View {
    let url: URL
    let readOnly: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original = ""
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var confirmDiscard = false
    @State private var fontSize: CGFloat = 13

    private var dirty: Bool { text != original }

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    ContentUnavailableView("Cannot open this file", systemImage: "doc.questionmark", description: Text(loadError))
                } else {
                    CodeTextView(text: $text, editable: !readOnly, fontSize: fontSize)
                        .ignoresSafeArea(.container, edges: .bottom)
                }
            }
            .navigationTitle(url.lastPathComponent + (dirty ? " •" : ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(dirty ? "Cancel" : "Done") { dirty ? (confirmDiscard = true) : dismiss() }
                }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(close: true) }
                            .disabled(!dirty)
                            .keyboardShortcut("s", modifiers: .command)
                    }
                }
                ToolbarItemGroup(placement: .secondaryAction) {
                    Button { fontSize = min(24, fontSize + 1) } label: { Label("Bigger Text", systemImage: "textformat.size.larger") }
                    Button { fontSize = max(9, fontSize - 1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
                    ShareLink(item: url)
                }
            }
            .interactiveDismissDisabled(dirty)
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Save") { save(close: true) }
                Button("Discard Changes", role: .destructive) { dismiss() }
            }
            .alert("Could not save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(saveError ?? "") }
        }
        .task { load() }
    }

    private func load() {
        do {
            let data = try Data(contentsOf: url)
            guard data.count < 4 * 1024 * 1024 else { loadError = "The file is larger than 4 MB. Open it from the terminal instead."; return }
            guard let string = String(data: data, encoding: .utf8) else { loadError = "This file is not UTF-8 text."; return }
            text = string
            original = string
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save(close: Bool) {
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            original = text
            if close { dismiss() }
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// UITextView configured for code (SwiftUI's TextEditor cannot turn off smart quotes reliably).
struct CodeTextView: UIViewRepresentable {
    @Binding var text: String
    let editable: Bool
    let fontSize: CGFloat

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.keyboardType = .asciiCapable
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        view.keyboardDismissMode = .interactive
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        view.isEditable = editable
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ textView: UITextView) { text.wrappedValue = textView.text }
    }
}
