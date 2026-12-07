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
    private(set) var loadError: String?
    private(set) var saveError: String?
    @ObservationIgnored private let url: URL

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

    init(url: URL = AppPaths.snippets) {
        self.url = url
        do {
            snippets = try JSONDecoder().decode([Snippet].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            snippets = Self.defaults
        } catch {
            snippets = Self.defaults
            loadError = "Could not load saved snippets. \(error.localizedDescription)"
        }
    }

    @discardableResult
    func upsert(_ snippet: Snippet) -> Bool {
        var updated = snippets
        if let index = updated.firstIndex(where: { $0.id == snippet.id }) {
            updated[index] = snippet
        } else {
            updated.append(snippet)
        }
        return save(updated)
    }

    @discardableResult
    func remove(at offsets: IndexSet) -> Bool {
        var updated = snippets
        updated.remove(atOffsets: offsets)
        return save(updated)
    }

    @discardableResult
    func move(from source: IndexSet, to destination: Int) -> Bool {
        var updated = snippets
        updated.move(fromOffsets: source, toOffset: destination)
        return save(updated)
    }

    private func save(_ updated: [Snippet]) -> Bool {
        if let loadError {
            saveError = loadError
            return false
        }
        do {
            try JSONEncoder().encode(updated).write(to: url, options: .atomic)
            snippets = updated
            saveError = nil
            return true
        } catch {
            saveError = "Could not save snippets. \(error.localizedDescription)"
            return false
        }
    }
}
