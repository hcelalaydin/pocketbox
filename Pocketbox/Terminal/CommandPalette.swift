import SwiftUI

/// ⌘K: search every action, recipe, snippet and tab from one field.
struct CommandPalette: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(TerminalSheets.self) private var terminalSheets
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    let onSelect: (@escaping @MainActor () -> Void) -> Void

    private struct Item: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let symbol: String
        let section: String
        let action: @MainActor () -> Void
    }

    private var items: [Item] {
        var items: [Item] = []
        let session = model.sessions.session(scene.focusedSessionID)
        items.append(Item(id: "new", title: "New Tab", subtitle: "⌘T", symbol: "plus", section: "Actions") { model.newTab(in: scene) })
        if scene.isWide {
            items.append(Item(id: "split", title: "Split Pane", subtitle: "⌘D", symbol: "rectangle.split.2x1", section: "Actions") { model.newTab(in: scene, split: true) })
        }
        items.append(Item(id: "scan", title: "Scan my network", subtitle: "pocketbox-lan-scan", symbol: "dot.radiowaves.left.and.right", section: "Actions") {
            model.runInNewTab("pocketbox-lan-scan", title: "Network scan", directory: nil, in: scene)
        })
        if let session {
            if session.isAlive, session.status == .running {
                items.append(Item(id: "attach", title: "Attach Image", subtitle: nil, symbol: "paperclip", section: "Actions") {
                    scene.tab = .terminal
                    terminalSheets.presented = .attachImage(session.id)
                })
            }
            items.append(Item(id: "find", title: "Find in Output", subtitle: "⌘F", symbol: "magnifyingglass", section: "Actions") {
                terminalSheets.presented = .findInOutput(session.id)
            })
            items.append(Item(id: "ctrlc", title: "Interrupt current command", subtitle: "Ctrl-C", symbol: "stop.circle", section: "Actions") { session.interrupt() })
            items.append(Item(id: "clear", title: "Clear screen", subtitle: "⌘⇧K", symbol: "eraser", section: "Actions") { session.clearScreen() })
            items.append(Item(id: "restart", title: "Restart shell in this tab", subtitle: nil, symbol: "arrow.clockwise", section: "Actions") { session.restart() })
            items.append(Item(id: "close", title: "Close tab", subtitle: "⌘W", symbol: "xmark", section: "Actions") { model.close(session) })
        }
        items.append(Item(id: "bigger", title: "Bigger text", subtitle: "⌘+", symbol: "textformat.size.larger", section: "Actions") { model.sessionRequestsFontSizeChange(1) })
        items.append(Item(id: "smaller", title: "Smaller text", subtitle: "⌘-", symbol: "textformat.size.smaller", section: "Actions") { model.sessionRequestsFontSizeChange(-1) })
        for port in model.ports.ports {
            items.append(Item(id: "port\(port.port)", title: "Open localhost:\(port.port)", subtitle: port.hint, symbol: "safari", section: "Servers") { model.open(port.localURL, in: scene) })
        }
        for (index, tab) in model.sessions.sessions.enumerated() {
            items.append(Item(id: "tab\(tab.id)", title: tab.title, subtitle: index < 9 ? "⌘\(index + 1)" : nil, symbol: "rectangle.on.rectangle", section: "Tabs") {
                scene.show(tab.id)
            })
        }
        if let session {
            for snippet in model.snippets.snippets {
                items.append(Item(id: "snip\(snippet.id)", title: snippet.title, subtitle: snippet.command, symbol: "bolt", section: "Snippets") {
                    session.paste(snippet.command)
                    if snippet.runImmediately, !snippet.command.contains(where: \.isNewline) {
                        session.send(text: "\r")
                    }
                    scene.tab = .terminal
                })
            }
        }
        for recipe in model.recipes.recipes {
            items.append(Item(id: "recipe\(recipe.id)", title: "Run recipe: \(recipe.name)", subtitle: recipe.summary, symbol: recipe.icon, section: "Recipes") { model.run(recipe: recipe, in: scene) })
        }
        for tab in AppModel.Tab.allCases {
            items.append(Item(id: "go\(tab.rawValue)", title: "Go to \(tab.rawValue.capitalized)", subtitle: nil, symbol: "arrow.right.circle", section: "Navigate") { scene.tab = tab })
        }
        items.append(Item(id: "guides", title: "Guides", subtitle: nil, symbol: "book", section: "Navigate") { scene.showGuides = true })
        return items
    }

    private var filtered: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { item in
            item.title.lowercased().contains(q) || (item.subtitle?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let groups = Dictionary(grouping: filtered, by: \.section)
                ForEach(["Actions", "Servers", "Tabs", "Snippets", "Recipes", "Navigate"], id: \.self) { section in
                    if let entries = groups[section], !entries.isEmpty {
                        Section(section) {
                            ForEach(entries) { item in
                                Button {
                                    onSelect(item.action)
                                } label: {
                                    Label {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title).foregroundStyle(.primary).lineLimit(2)
                                            if let subtitle = item.subtitle, !subtitle.isEmpty {
                                                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                        }
                                    } icon: {
                                        Image(systemName: item.symbol)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Type a command, recipe or snippet")
            .searchFocused($searchFocused)
            .onSubmit(of: .search) {
                if let item = filtered.first { onSelect(item.action) }
            }
            .task { searchFocused = true }
            .navigationTitle("Command Palette")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .overlay {
                if filtered.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }
    }
}

/// Add, edit and reorder snippets.
struct SnippetsEditor: View {
    @Environment(AppModel.self) private var model
    @State private var editing: SnippetStore.Snippet?

    var body: some View {
        let store = model.snippets
        let canEdit = store.loadError == nil
        List {
            if let error = store.loadError ?? store.saveError {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            ForEach(store.snippets) { snippet in
                Button { editing = snippet } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snippet.title).foregroundStyle(.primary)
                        Text(snippet.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .disabled(!canEdit)
                .deleteDisabled(!canEdit)
                .moveDisabled(!canEdit)
            }
            .onDelete { store.remove(at: $0) }
            .onMove { store.move(from: $0, to: $1) }
        }
        .navigationTitle("Snippets")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = SnippetStore.Snippet(title: "", command: "") } label: { Label("Add", systemImage: "plus") }
                    .disabled(!canEdit)
            }
            ToolbarItem(placement: .secondaryAction) { EditButton().disabled(!canEdit) }
        }
        .sheet(item: $editing) { snippet in
            SnippetForm(snippet: snippet, store: store)
        }
    }
}

struct SnippetForm: View {
    @State var snippet: SnippetStore.Snippet
    let store: SnippetStore
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle")
                }
                TextField("Title", text: $snippet.title)
                TextField("Command", text: $snippet.command, axis: .vertical)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(2...6)
                Toggle("Press Return after typing", isOn: $snippet.runImmediately)
            }
            .navigationTitle(snippet.title.isEmpty ? "New Snippet" : snippet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = snippet
                        if updated.title.isEmpty { updated.title = updated.command }
                        if store.upsert(updated) {
                            dismiss()
                        } else {
                            saveError = store.saveError
                        }
                    }
                    .disabled(snippet.command.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
