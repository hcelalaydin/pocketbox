import Foundation
import Observation

/// Bundled recipes plus the user's edits and own recipes. Edits are stored in
/// Application Support and never overwrite the bundled originals, so "Reset"
/// always works.
@Observable
final class RecipeStore {
    private(set) var recipes: [Recipe] = []

    init() { reload() }

    func reload() {
        var byID: [String: Recipe] = [:]
        if let folder = Bundle.main.url(forResource: "Recipes", withExtension: nil),
           let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "sh" {
                let id = file.deletingPathExtension().lastPathComponent
                if let text = try? String(contentsOf: file, encoding: .utf8) {
                    byID[id] = Recipe.parse(id: id, script: text)
                }
            }
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: AppPaths.userRecipes, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "sh" {
                let id = file.deletingPathExtension().lastPathComponent
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                var recipe = Recipe.parse(id: id, script: text)
                recipe.isUserCreated = byID[id] == nil
                recipe.isCustomized = true
                byID[id] = recipe
            }
        }
        recipes = byID.values.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    func recipe(_ id: String) -> Recipe? { recipes.first { $0.id == id } }

    var categories: [(name: String, recipes: [Recipe])] {
        var order: [String] = []
        var grouped: [String: [Recipe]] = [:]
        for recipe in recipes {
            if grouped[recipe.category] == nil { order.append(recipe.category) }
            grouped[recipe.category, default: []].append(recipe)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }

    func save(id: String, script: String) {
        let script = Recipe.normalizedScript(script)
        try? script.write(to: AppPaths.userRecipes.appending(path: "\(id).sh"), atomically: true, encoding: .utf8)
        reload()
    }

    /// Drops the user's edits (or deletes a user-created recipe).
    func reset(id: String) {
        try? FileManager.default.removeItem(at: AppPaths.userRecipes.appending(path: "\(id).sh"))
        reload()
    }

    func create(name: String) -> Recipe {
        var id = Recipe.makeID(from: name)
        while recipe(id) != nil { id += "-2" }
        save(id: id, script: Recipe.template(name: name))
        return recipe(id) ?? Recipe.parse(id: id, script: Recipe.template(name: name))
    }

    /// The shell command a terminal tab runs for this recipe. The script is
    /// written into Linux first, so what runs is exactly what the user saw.
    func prepareRun(_ recipe: Recipe, in environment: LinuxEnvironment) throws -> String {
        let path = "/opt/pocketbox/recipes/\(recipe.id).sh"
        try environment.writeGuestFile(path, text: recipe.script, mode: 0o755)
        return "sh \(Formatting.shellQuote(path))"
    }
}
