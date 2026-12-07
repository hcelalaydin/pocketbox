import SwiftUI
import UIKit
import MapKit

/// Running guest processes, refreshed every two seconds. Swipe to stop one.
struct ProcessListView: View {
    @State private var processes: [Row] = []
    @State private var confirmKill: Row?
    @State private var refreshToken = 0

    nonisolated struct Row: Identifiable, Hashable, Sendable {
        let pid: Int
        let parent: Int
        let name: String
        let zombie: Bool
        let depth: Int
        var id: Int { pid }

        static func organized(_ rows: [Row]) -> [Row] {
            let sorted = rows.sorted { $0.pid < $1.pid }
            let children = Dictionary(grouping: sorted, by: \.parent)
            let pids = Set(sorted.map(\.pid))
            var visited = Set<Int>()
            var ordered: [Row] = []

            func visit(_ root: Row) {
                var stack = [(row: root, depth: 0)]
                while let (row, depth) = stack.popLast() {
                    guard visited.insert(row.pid).inserted else { continue }
                    ordered.append(Row(pid: row.pid, parent: row.parent, name: row.name, zombie: row.zombie, depth: depth))
                    for child in (children[row.pid] ?? []).reversed() {
                        stack.append((child, depth + 1))
                    }
                }
            }

            for root in sorted where !pids.contains(root.parent) { visit(root) }
            // A snapshot can also contain a disconnected group or a cycle.
            for row in sorted where !visited.contains(row.pid) { visit(row) }
            return ordered
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(processes) { process in
                    HStack(spacing: 10) {
                        Text("\(process.pid)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                        Text(String(repeating: "  ", count: min(process.depth, 6)) + process.name)
                            .font(.body.monospaced())
                            .lineLimit(1)
                        Spacer()
                        if process.zombie { Text("exited").font(.caption).foregroundStyle(.secondary) }
                    }
                    .swipeActions {
                        if process.pid > 1 {
                            Button("Stop") { signal(15, process: process) }
                                .tint(.orange)
                            Button("Kill", role: .destructive) { confirmKill = process }
                        }
                    }
                    .contextMenu {
                        if process.pid > 1 {
                            Button { signal(15, process: process) } label: { Label("Stop (SIGTERM)", systemImage: "stop") }
                            Button { signal(2, process: process) } label: { Label("Interrupt (SIGINT)", systemImage: "hand.raised") }
                            Button(role: .destructive) { confirmKill = process } label: { Label("Kill (SIGKILL)", systemImage: "xmark.octagon") }
                        }
                    }
                }
            } footer: {
                Text("Swipe left on a process to stop it. Stop asks it to quit; Kill ends it immediately.")
            }
        }
        .navigationTitle("Processes (\(processes.count))")
        .task(id: refreshToken) {
            while !Task.isCancelled {
                let rows = await Task.detached(priority: .utility) {
                    Row.organized(PBRuntime.shared().processes().map {
                        Row(pid: Int($0.pid), parent: Int($0.parentPid), name: $0.name, zombie: $0.zombie, depth: 0)
                    })
                }.value
                guard !Task.isCancelled else { return }
                processes = rows
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .confirmationDialog("Kill \(confirmKill?.name ?? "")?", isPresented: Binding(get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } }), titleVisibility: .visible, presenting: confirmKill) { process in
            Button("Kill", role: .destructive) { signal(9, process: process) }
        } message: { _ in
            Text("Unsaved work in this program is lost.")
        }
    }

    private func signal(_ number: Int32, process: Row) {
        Task {
            let sent = await Task.detached(priority: .userInitiated) {
                PBRuntime.shared().sendSignal(number, toPid: Int32(process.pid))
            }.value
            if sent {
                refreshToken += 1
            }
        }
    }
}

/// Output of init and the kernel console.
struct ConsoleLogView: View {
    @State private var text = ""

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Nothing logged yet." : text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("System Console")
        .toolbar {
            ToolbarItem { ShareLink(item: text).disabled(text.isEmpty) }
        }
        .task {
            while !Task.isCancelled {
                let latest = PBRuntime.shared().consoleLog
                if latest != text { text = latest }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// The Session Journal: list and map of where sessions ran.
struct JournalView: View {
    @Environment(AppModel.self) private var model
    @State private var showMap = false
    @State private var confirmClear = false
    @State private var clearError: String?

    var body: some View {
        let journal = model.journal
        let entries = journal.entries
        List {
            Section {
                Toggle("Session Journal", isOn: Binding(get: { model.keepAlive.journalEnabled },
                                                        set: { $0 ? model.keepAlive.enableJournal() : (model.keepAlive.journalEnabled = false) }))
            } footer: {
                Text("Records when and roughly where (about 100 m) your sessions, servers and recipes ran. Locations stay on this device. While it is on, iOS keeps your sessions running in the background.")
            }
            if showMap {
                Section {
                    Map {
                        ForEach(entries.filter { $0.coordinate != nil }) { entry in
                            Marker(entry.detail, systemImage: entry.symbol, coordinate: entry.coordinate!)
                        }
                    }
                    .frame(height: 280)
                    .listRowInsets(EdgeInsets())
                }
            }
            Section("History") {
                if journal.isLoading {
                    ProgressView().accessibilityLabel("Loading journal")
                } else if entries.isEmpty {
                    Text("Nothing recorded yet.").foregroundStyle(.secondary)
                }
                ForEach(entries.prefix(300)) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: entry.symbol).foregroundStyle(.tint).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.detail).lineLimit(2)
                            Text(entry.date, format: .dateTime.day().month().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if entry.coordinate != nil { Image(systemName: "mappin").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle("Session Journal")
        .toolbar {
            ToolbarItemGroup {
                Button { withAnimation { showMap.toggle() } } label: { Label("Map", systemImage: showMap ? "map.fill" : "map") }
                Button(role: .destructive) { confirmClear = true } label: { Label("Clear", systemImage: "trash") }
                    .disabled(entries.isEmpty || journal.isLoading || journal.isClearing)
            }
        }
        .confirmationDialog("Clear the journal?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Journal", role: .destructive) {
                Task {
                    do {
                        try await journal.clear()
                    } catch {
                        clearError = error.localizedDescription
                    }
                }
            }
        } message: {
            Text("All \(entries.count) entries are deleted from this device.")
        }
        .alert("Couldn’t Clear Journal", isPresented: Binding(get: { clearError != nil }, set: {
            if !$0 { clearError = nil }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(clearError ?? "")
        }
    }
}

/// Export and import of the whole Linux system as .tar.gz.
struct SnapshotsView: View {
    @Environment(AppModel.self) private var model
    @State private var files: [URL] = []
    @State private var working: String?
    @State private var progress: Double?
    @State private var error: String?
    @State private var importing = false
    @State private var pendingAction: SnapshotAction?

    private enum SnapshotAction {
        case restore(URL)
        case delete(URL)

        var title: String {
            switch self {
            case .restore: "Restore this snapshot?"
            case .delete: "Delete this snapshot?"
            }
        }
    }

    var body: some View {
        List {
            Section {
                Button { createSnapshot() } label: { Label("Create Snapshot Now", systemImage: "camera.aperture") }
                    .disabled(working != nil)
                Button { importing = true } label: { Label("Import Snapshot…", systemImage: "square.and.arrow.down") }
                    .disabled(working != nil)
                if let working {
                    VStack(alignment: .leading) {
                        Text(working).font(.footnote)
                        if let progress {
                            ProgressView(value: progress)
                        } else {
                            ProgressView()
                        }
                    }
                }
            } footer: {
                Text("A snapshot is the whole Linux system (installed packages, settings, home folder) as a .tar.gz file in Files > Pocketbox > Snapshots. Your ~/projects folder is not included; it already lives in the Files app. For a consistent snapshot, stop running programs first.")
            }
            Section("Saved snapshots") {
                if files.isEmpty { Text("No snapshots yet.").foregroundStyle(.secondary) }
                ForEach(files, id: \.self) { url in
                    snapshotRow(url)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { SystemChangeBanner().padding(.horizontal) }
        .navigationTitle("Snapshots")
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.gzip, .data]) { result in
            switch result {
            case .success(let url): importSnapshot(url)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .alert("Snapshot failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .confirmationDialog(pendingAction?.title ?? "",
                            isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
                            titleVisibility: .visible, presenting: pendingAction) { action in
            switch action {
            case .restore(let url):
                Button("Restore on Next Launch", role: .destructive) { model.environment.scheduleRestore(url) }
            case .delete(let url):
                Button("Delete Snapshot", role: .destructive) { deleteSnapshot(url) }
            }
        } message: { action in
            switch action {
            case .restore:
                Text("Pocketbox will replace the Linux system on next launch and keep your projects.")
            case .delete(let url):
                Text(isScheduledForRestore(url)
                     ? "This will permanently delete the backup and cancel its scheduled restore."
                     : "This will permanently delete the backup.")
            }
        }
    }

    private func snapshotRow(_ url: URL) -> some View {
        let name = url.deletingPathExtension().deletingPathExtension().lastPathComponent
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Menu {
            Button { pendingAction = .restore(url) } label: { Label("Restore", systemImage: "arrow.counterclockwise") }
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) { pendingAction = .delete(url) } label: { Label("Delete", systemImage: "trash") }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(name)
                    Text(Formatting.fileSize(Int64(size))).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", role: .destructive) { pendingAction = .delete(url) }
            Button("Restore") { pendingAction = .restore(url) }.tint(.blue)
        }
    }

    private func reload() {
        files = ((try? FileManager.default.contentsOfDirectory(at: AppPaths.snapshots,
                                                             includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".tar.gz") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func createSnapshot() {
        let title = "Creating snapshot"
        progress = 0
        runSnapshotOperation(title) {
            try SnapshotArchive.create { fraction in
                Task { @MainActor in
                    if working == title { progress = fraction }
                }
            }
        }
    }

    private func importSnapshot(_ url: URL) {
        progress = nil
        runSnapshotOperation("Importing snapshot") {
            try SnapshotArchive.importFile(url)
        }
    }

    private func runSnapshotOperation(_ title: String, operation: @escaping @Sendable () throws -> Void) {
        working = title
        Task {
            defer { working = nil }
            do {
                try await Task.detached(priority: .userInitiated, operation: operation).value
                reload()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func isScheduledForRestore(_ url: URL) -> Bool {
        guard case .restore(let name) = model.environment.pendingSystemChange else { return false }
        return name == url.lastPathComponent
    }

    private func deleteSnapshot(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
            if isScheduledForRestore(url) { model.environment.cancelPendingSystemChange() }
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct SystemChangeBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 8) {
            if let change = model.environment.pendingSystemChange {
                switch change {
                case .reset:
                    banner("Linux reset scheduled",
                           message: "Quit Pocketbox from the app switcher, then reopen it to reset Linux.", action: "Cancel") {
                        model.environment.cancelPendingSystemChange()
                    }
                case .restore(let name):
                    banner("Snapshot restore scheduled",
                           message: "Quit Pocketbox from the app switcher, then reopen it to restore \(name).", action: "Cancel") {
                        model.environment.cancelPendingSystemChange()
                    }
                }
            }
            if let message = model.environment.restoreErrorMessage {
                banner("Snapshot restore failed", message: message, action: "Dismiss") {
                    model.environment.restoreErrorMessage = nil
                }
            }
        }
    }

    private func banner(_ title: String, message: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold))
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action, action: perform).buttonStyle(.bordered)
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
    }
}
