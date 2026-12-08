import SwiftUI

/// Recipe catalog: one-tap setup scripts, every line visible and editable.
struct RecipesView: View {
    @Environment(AppModel.self) private var model
    @State private var creating = false
    @State private var newName = ""
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Text("Recipes are shell scripts that set things up for you. Tap one to read exactly what it runs before you start it, or change it to suit you.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(model.recipes.categories, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.recipes) { recipe in
                            NavigationLink(value: recipe.id) { RecipeRow(recipe: recipe) }
                        }
                    }
                }
            }
            .navigationTitle("Recipes")
            .navigationDestination(for: String.self) { id in
                if let recipe = model.recipes.recipe(id) { RecipeDetailView(recipe: recipe) }
            }
            .toolbar {
                Button { newName = ""; creating = true } label: { Label("New Recipe", systemImage: "plus") }
            }
            .alert("New Recipe", isPresented: $creating) {
                TextField("Name", text: $newName)
                Button("Create") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    let recipe = model.recipes.create(name: name)
                    path.append(recipe.id)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Starts from a small template you can edit.")
            }
        }
    }
}

struct RecipeRow: View {
    let recipe: Recipe

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: recipe.icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(recipe.name).font(.body.weight(.semibold))
                    if recipe.isCustomized && !recipe.isUserCreated {
                        Text("Edited").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.orange.opacity(0.2), in: .capsule)
                    }
                }
                Text(recipe.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text([recipe.size.isEmpty ? nil : recipe.size, recipe.needsNetwork ? "needs internet" : "works offline"]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct RecipeDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State private var editing = false
    @State private var draft = Data()
    @State private var confirmReset = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    RecipeRow(recipe: recipe)
                    let canRun = !editing && model.environment.phase.isRunning
                    Button {
                        model.run(recipe: recipe, in: scene)
                    } label: {
                        Label("Run in New Tab", systemImage: "play.fill")
                            .foregroundStyle(canRun ? AccentPalette.foreground : Color.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canRun)
                    if !model.environment.phase.isRunning {
                        Text("Available once Linux has started.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !recipe.dataNotice.isEmpty {
                Section("Your data") {
                    Label { Text(recipe.dataNotice).font(.callout) } icon: { Image(systemName: "hand.raised") }
                }
            }
            if !recipe.runs.isEmpty {
                Section("What it does") {
                    ForEach(recipe.runs, id: \.self) { line in
                        Label { Text(line).font(.callout.monospaced()) } icon: { Image(systemName: "chevron.right") }
                    }
                }
            }
            Section {
                if editing {
                    CodeTextView(contents: $draft, editable: true, font: .monospacedSystemFont(ofSize: 12, weight: .regular))
                        .frame(minHeight: 360)
                        .listRowInsets(EdgeInsets())
                } else {
                    ScrollView(.horizontal) {
                        Text(recipe.script)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding(.vertical, 6)
                    }
                }
            } header: {
                Text("The full script")
            } footer: {
                Text("Runs as root inside Pocketbox's Linux. It cannot reach anything outside the app.")
            }
        }
        .navigationTitle(recipe.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if editing {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.recipes.save(id: recipe.id, script: String(decoding: draft, as: UTF8.self))
                        editing = false
                    }
                }
            } else {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            draft = Data(recipe.script.utf8)
                            editing = true
                        } label: { Label("Edit Script", systemImage: "pencil") }
                        ShareLink(item: recipe.script, preview: SharePreview("\(recipe.id).sh"))
                        if recipe.isCustomized {
                            Button(role: .destructive) { confirmReset = true } label: {
                                Label(recipe.isUserCreated ? "Delete Recipe" : "Reset to Original", systemImage: "arrow.uturn.backward")
                            }
                        }
                    } label: { Label("More", systemImage: "ellipsis.circle") }
                }
            }
        }
        .confirmationDialog(recipe.isUserCreated ? "Delete this recipe?" : "Reset to the original script?",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button(recipe.isUserCreated ? "Delete" : "Reset", role: .destructive) {
                model.recipes.reset(id: recipe.id)
                if recipe.isUserCreated, model.recipes.recipe(recipe.id) == nil {
                    dismiss()
                }
            }
        }
    }
}
