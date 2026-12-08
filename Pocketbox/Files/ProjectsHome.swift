import SwiftUI

/// Projects section shown at the top of the `~/projects` root in the Files tab.
struct ProjectsHomeSection: View {
    let projects: [DetectedProject]
    let onOpenFolder: (DetectedProject) -> Void
    let onOpenTerminal: (DetectedProject) -> Void
    let onStartClaude: (DetectedProject) -> Void
    let onRunDevServer: (DetectedProject, String) -> Void
    let onNewFolder: () -> Void

    var body: some View {
        Section("Projects") {
            if projects.isEmpty {
                emptyState
            } else {
                ForEach(projects) { project in
                    ProjectRow(
                        project: project,
                        onOpenFolder: { onOpenFolder(project) },
                        onOpenTerminal: { onOpenTerminal(project) },
                        onStartClaude: { onStartClaude(project) },
                        onRunDevServer: { command in onRunDevServer(project, command) }
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No project folders yet. Create one here or clone a repo from the terminal.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(action: onNewFolder) {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}

private struct ProjectRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let project: DetectedProject
    let onOpenFolder: () -> Void
    let onOpenTerminal: () -> Void
    let onStartClaude: () -> Void
    let onRunDevServer: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            applyAccessibilityActions(to: openFolderButton)

            Menu {
                actionMenuItems
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Actions for \(project.name)")
            .accessibilityHint(project.devCommand != nil
                               ? "Open terminal, start Claude, or run dev server"
                               : "Open terminal or start Claude")
        }
        .contextMenu { actionMenuItems }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(action: onOpenTerminal) {
                Label("Open Terminal Here", systemImage: "apple.terminal")
            }
            .tint(.blue)
            Button(action: onStartClaude) {
                Label("Start Claude Here", systemImage: "sparkles")
            }
            .tint(.indigo)
            if let devCommand = project.devCommand {
                Button { onRunDevServer(devCommand) } label: {
                    Label("Run Dev Server", systemImage: "play.fill")
                }
                .tint(.green)
            }
        }
    }

    private var openFolderButton: some View {
        Button(action: onOpenFolder) {
            HStack(spacing: 12) {
                Image(systemName: project.stack?.symbol ?? "folder.fill")
                    .font(.body)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 7))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    headerRow
                    if project.gitBranch != nil || project.modified != nil {
                        metadataRow
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens folder")
    }

    @ViewBuilder
    private var headerRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                if let stack = project.stack {
                    stackBadge(stack)
                }
            }
        } else {
            HStack(spacing: 6) {
                Text(project.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let stack = project.stack {
                    stackBadge(stack)
                }
            }
        }
    }

    @ViewBuilder
    private var metadataRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                metadataItems
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                metadataItems
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var metadataItems: some View {
        if let branch = project.gitBranch {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .accessibilityHidden(true)
                Text(branch)
                    .lineLimit(1)
                    .accessibilityLabel("branch \(branch)")
            }
        }
        if let modified = project.modified {
            Text(modified, format: .relative(presentation: .named))
                .lineLimit(1)
        }
    }

    private func stackBadge(_ stack: ProjectStack) -> some View {
        Text(stack.badgeText)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(badgeTint(for: stack).opacity(0.18), in: .capsule)
    }

    private func badgeTint(for stack: ProjectStack) -> Color {
        switch stack {
        case .node: .green
        case .python: .blue
        case .rust: .orange
        case .go: .cyan
        case .staticSite: .purple
        }
    }

    @ViewBuilder
    private var actionMenuItems: some View {
        Button(action: onOpenTerminal) {
            Label("Open Terminal Here", systemImage: "apple.terminal")
        }
        Button(action: onStartClaude) {
            Label("Start Claude Here", systemImage: "sparkles")
        }
        if let devCommand = project.devCommand {
            Button { onRunDevServer(devCommand) } label: {
                Label("Run Dev Server", systemImage: "play.fill")
            }
        }
    }

    @ViewBuilder
    private func applyAccessibilityActions<Content: View>(to view: Content) -> some View {
        if let devCommand = project.devCommand {
            view
                .accessibilityAction(named: "Open Terminal Here") { onOpenTerminal() }
                .accessibilityAction(named: "Start Claude Here") { onStartClaude() }
                .accessibilityAction(named: "Run Dev Server") { onRunDevServer(devCommand) }
        } else {
            view
                .accessibilityAction(named: "Open Terminal Here") { onOpenTerminal() }
                .accessibilityAction(named: "Start Claude Here") { onStartClaude() }
        }
    }
}
