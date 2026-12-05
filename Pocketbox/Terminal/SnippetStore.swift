import Foundation
import Observation
import SwiftUI

/// Saved commands, one tap away from the key bar and the command palette.
@Observable
final class SnippetStore {
    struct Snippet: Codable, Identifiable, Hashable {
        var id = UUID()
        var title: String
        var command: String
        /// Press Return after typing it.
        var runImmediately: Bool = true
    }

    private(set) var snippets: [Snippet] = []

    static let defaults: [Snippet] = [
        Snippet(title: "Start Claude Code", command: "claude"),
        Snippet(title: "Continue last Claude chat", command: "claude --continue"),
        Snippet(title: "Vite dev server", command: "npm run dev"),
        Snippet(title: "Serve this folder", command: "command -v httpd >/dev/null || apk add busybox-extras; httpd -f -v -p 127.0.0.1:8080 -h ."),
        Snippet(title: "Python web server", command: "python3 -m http.server 8000 --bind 127.0.0.1"),
        Snippet(title: "git status", command: "git status"),
        Snippet(title: "Disk usage here", command: "du -sh * | sort -h"),
        Snippet(title: "Go to projects", command: "cd ~/projects && ls"),
    ]

    init() {
        if let data = try? Data(contentsOf: AppPaths.snippets),
           let decoded = try? JSONDecoder().decode([Snippet].self, from: data) {
            snippets = decoded
        } else {
            snippets = Self.defaults
        }
    }

    func upsert(_ snippet: Snippet) {
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            snippets[index] = snippet
        } else {
            snippets.append(snippet)
        }
        save()
    }

    func remove(at offsets: IndexSet) {
        snippets.remove(atOffsets: offsets)
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        snippets.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snippets) {
            try? data.write(to: AppPaths.snippets, options: .atomic)
        }
    }
}
