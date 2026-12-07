import Foundation

/// A setup recipe: a plain POSIX shell script with a small header.
///
///     #!/bin/sh
///     # name: Claude Code
///     # summary: Anthropic's coding agent, from the official apk repository.
///     # category: AI coding
///     # icon: sparkles
///     # size: about 120 MB download
///     # network: yes
///     # runs: apk add bash curl git ripgrep
///     # runs: apk add claude-code
///     # ---
///
/// Everything a recipe does is in the script; the header only describes it.
nonisolated struct Recipe: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var summary: String
    var category: String
    var icon: String
    var size: String
    var needsNetwork: Bool
    var runs: [String]
    /// What the installed tool sends to a third-party service (shown and confirmed before the first run).
    var dataNotice: String = ""
    var order: Int
    var script: String
    /// True when the user edited the bundled version (or created it).
    var isCustomized: Bool = false
    var isUserCreated: Bool = false

    /// Parses a recipe script. Unknown header keys are ignored; a script with
    /// no header still works, named after its id.
    static func parse(id: String, script: String) -> Recipe {
        let script = normalizedScript(script)
        var recipe = Recipe(id: id, name: id, summary: "", category: "Other", icon: "shippingbox",
                            size: "", needsNetwork: false, runs: [], order: 1000, script: script)
        for rawLine in script.split(separator: "\n", omittingEmptySubsequences: false).prefix(60) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#!") { continue }
            guard line.hasPrefix("#") else { break }
            let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if body == "---" { break }
            guard let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "name": recipe.name = value
            case "summary": recipe.summary = recipe.summary.isEmpty ? value : recipe.summary + " " + value
            case "category": recipe.category = value
            case "icon": recipe.icon = value
            case "size": recipe.size = value
            case "network": recipe.needsNetwork = ["yes", "true", "1"].contains(value.lowercased())
            case "runs": recipe.runs.append(value)
            case "data": recipe.dataNotice = recipe.dataNotice.isEmpty ? value : recipe.dataNotice + " " + value
            case "order": recipe.order = Int(value) ?? recipe.order
            default: break
            }
        }
        return recipe
    }

    static func normalizedScript(_ script: String) -> String {
        script.replacingOccurrences(of: "\r\n", with: "\n")
    }

    /// File-name safe id for a user-created recipe.
    static func makeID(from name: String) -> String {
        let slug = name.lowercased().map { ($0.isASCII && ($0.isLetter || $0.isNumber)) ? $0 : "-" }
        let joined = String(slug).split(separator: "-").joined(separator: "-")
        return joined.isEmpty ? "recipe-\(Int(Date().timeIntervalSince1970))" : String(joined.prefix(40))
    }

    static func template(name: String) -> String {
        let name = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        return """
        #!/bin/sh
        # name: \(name)
        # summary: Describe what this recipe sets up.
        # category: My recipes
        # icon: hammer
        # network: yes
        # runs: apk add git
        # ---
        set -e
        . /opt/pocketbox/recipes/lib.sh
        PB_STEPS=1

        pb_step "Installing packages"
        pb_apk git

        pb_done \(Formatting.shellQuote(name + " is ready"))

        """
    }
}
