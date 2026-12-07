import SwiftUI
import UIKit

/// A plain-text editor for code and config files, with monospaced text and
/// no autocorrection. Saves atomically and warns before discarding changes.
struct FileEditorView: View {
    let url: URL
    let root: URL
    let readOnly: Bool
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var contents = Data()
    @State private var snapshot: EditorFile.Snapshot?
    @State private var loading = false
    @State private var saving = false
    @State private var loadError: String?
    @State private var errorMessage: String?
    @State private var confirmDiscard = false
    @State private var closeOnOverwrite: Bool?
    @State private var saved: UUID?
    @State private var fontSizeOverride: CGFloat?
    @State private var preparingShare = false
    @State private var sharing: PreparedFile?
    @State private var showingShare = false

    private var dirty: Bool { snapshot?.hasEdits(contents) ?? false }
    private var fontSize: CGFloat { fontSizeOverride ?? CGFloat(model.appearance.fontSize) }
    private var file: EditorFile { EditorFile(url: url, root: root) }

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    ContentUnavailableView("Cannot open this file", systemImage: "doc.questionmark", description: Text(loadError))
                } else if snapshot == nil {
                    ProgressView("Opening file…")
                } else {
                    CodeTextView(contents: $contents, editable: !readOnly, font: model.appearance.font.font(size: fontSize))
                }
            }
            .overlay(alignment: .topTrailing) {
                if let saved {
                    Text("Saved")
                        .font(.caption.weight(.semibold))
                        .padding(8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(8)
                        .allowsHitTesting(false)
                        .task(id: saved) {
                            do {
                                try await Task.sleep(for: .seconds(1.5))
                                if self.saved == saved { self.saved = nil }
                            } catch { return }
                        }
                }
            }
            .navigationTitle(url.lastPathComponent + (dirty ? " •" : ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(dirty ? "Cancel" : "Done") { dirty ? (confirmDiscard = true) : dismiss() }
                        .disabled(saving)
                }
                if !readOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }
                            .disabled(!dirty || saving)
                            .keyboardShortcut("s", modifiers: .command)
                    }
                }
                ToolbarItemGroup(placement: .secondaryAction) {
                    Button { fontSizeOverride = min(28, fontSize + 1) } label: { Label("Bigger Text", systemImage: "textformat.size.larger") }
                    Button { fontSizeOverride = max(8, fontSize - 1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
                    Button(action: share) { Label("Share", systemImage: "square.and.arrow.up") }
                        .disabled(preparingShare || snapshot == nil)
                }
            }
            .interactiveDismissDisabled(dirty || saving)
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Save") { save(close: true) }
                Button("Discard Changes", role: .destructive) { dismiss() }
            }
            .alert("Changed on disk since you opened it", isPresented: Binding(
                get: { closeOnOverwrite != nil }, set: { if !$0 { closeOnOverwrite = nil } }
            ), presenting: closeOnOverwrite) { close in
                Button("Reload") { Task { await reload(discardEdits: true) } }
                Button("Overwrite", role: .destructive) { save(close: close, overwrite: true) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .sheet(isPresented: $showingShare, onDismiss: { sharing = nil }) {
                if let sharing { ShareSheet(items: [sharing.url]) }
            }
        }
        .task { await reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await reload() } }
        }
        .onChange(of: scene.reclaimToken) { _, _ in Task { await reload() } }
    }

    private func reload(discardEdits: Bool = false) async {
        guard !loading, !saving, discardEdits || !dirty else { return }
        let file = file
        let original = snapshot
        let startingContents = contents
        loading = true
        defer { loading = false }
        do {
            let latest = try await Task.detached(priority: .userInitiated) { try file.load() }.value
            guard !Task.isCancelled, !saving, snapshot == original, contents == startingContents else { return }
            contents = latest.bytes
            snapshot = latest
            loadError = nil
        } catch {
            guard !Task.isCancelled, !saving, snapshot == original, contents == startingContents else { return }
            if snapshot == nil { loadError = error.localizedDescription }
            else { errorMessage = "Could not reload the file. \(error.localizedDescription)" }
        }
    }

    private func save(close: Bool = false, overwrite: Bool = false) {
        guard !saving, !readOnly, dirty, let snapshot else { return }
        let bytes = contents
        saving = true
        Task {
            defer { saving = false }
            do {
                self.snapshot = try await file.save(bytes, basedOn: overwrite ? nil : snapshot)
                if close && !dirty { dismiss() }
                else { saved = UUID() }
            } catch EditorFile.Failure.changed {
                closeOnOverwrite = close
            } catch {
                errorMessage = "Could not save the file. \(error.localizedDescription)"
            }
        }
    }

    private func share() {
        guard !preparingShare else { return }
        let source = url
        let root = root
        preparingShare = true
        Task {
            defer { preparingShare = false }
            do {
                sharing = try await Task.detached(priority: .userInitiated) { try FilesTransfer.prepare(source, in: root) }.value
                showingShare = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// UITextView configured for code (SwiftUI's TextEditor cannot turn off smart quotes reliably).
struct CodeTextView: UIViewRepresentable {
    @Binding var contents: Data
    let editable: Bool
    let font: UIFont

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
        if !(view.text ?? "").utf8.elementsEqual(contents) { view.text = String(decoding: contents, as: UTF8.self) }
        if view.isEditable != editable { view.isEditable = editable }
        if view.font != font { view.font = font }
    }

    func makeCoordinator() -> Coordinator { Coordinator(contents: $contents) }

    final class Coordinator: NSObject, UITextViewDelegate {
        let contents: Binding<Data>
        init(contents: Binding<Data>) { self.contents = contents }
        func textViewDidChange(_ textView: UITextView) { contents.wrappedValue = Data(textView.text.utf8) }
    }
}
