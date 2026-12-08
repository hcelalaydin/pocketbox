import Foundation
import SwiftUI
import UIKit

nonisolated struct TerminalOutputSearch: Sendable {
    struct Match: Identifiable, Equatable, Sendable {
        let id: Int
        let text: String
    }

    private let lines: [Substring]

    @concurrent
    init(transcript: String) async {
        lines = transcript.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    }

    @concurrent
    func matches(for query: String) async throws -> [Match] {
        guard !query.isEmpty else { return [] }
        var matches: [Match] = []
        for (index, line) in lines.enumerated() {
            try Task.checkCancellation()
            if line.range(of: query, options: .caseInsensitive) != nil {
                matches.append(Match(id: index, text: String(line)))
            }
        }
        return matches
    }
}

struct FindInOutput: View {
    let session: TerminalSession
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var output: TerminalOutputSearch?
    @State private var result: (query: String, matches: [TerminalOutputSearch.Match])?
    @State private var copiedLine: Int?

    var body: some View {
        NavigationStack {
            List {
                if !query.isEmpty, let result, result.query == query {
                    Text(result.matches.count == 1 ? "1 matching line" : "\(result.matches.count) matching lines")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(result.matches, content: matchRow)
                } else if !query.isEmpty {
                    ProgressView("Searching…")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search output")
            .searchFocused($searchFocused)
            .onChange(of: query) { _, _ in copiedLine = nil }
            .task {
                let transcript = session.transcript()
                let output = await TerminalOutputSearch(transcript: transcript)
                guard !Task.isCancelled else { return }
                self.output = output
                searchFocused = true
            }
            .task(id: output == nil ? nil : query) { [query, output] in
                guard !query.isEmpty, let output,
                      let matches = try? await output.matches(for: query),
                      !Task.isCancelled, self.query == query else { return }
                result = (query, matches)
            }
            .navigationTitle("Find in Output")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func matchRow(_ match: TerminalOutputSearch.Match) -> some View {
        let copied = copiedLine == match.id
        return Button {
            UIPasteboard.general.string = match.text
            copiedLine = match.id
            UIAccessibility.post(notification: .announcement, argument: "Copied")
        } label: {
            HStack(spacing: 12) {
                Text(match.text)
                    .font(.body.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copies this line")
    }
}
