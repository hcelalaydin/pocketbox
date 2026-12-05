import SwiftUI
import UIKit
import MapKit

/// Running guest processes, refreshed every two seconds. Swipe to stop one.
struct ProcessListView: View {
    @Environment(AppModel.self) private var model
    @State private var processes: [Row] = []
    @State private var confirmKill: Row?

    struct Row: Identifiable, Hashable {
        let pid: Int
        let parent: Int
        let name: String
        let zombie: Bool
        let depth: Int
        var id: Int { pid }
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
                            Button("Stop") { _ = PBRuntime.shared().sendSignal(15, toPid: Int32(process.pid)); reload() }
                                .tint(.orange)
                            Button("Kill", role: .destructive) { confirmKill = process }
                        }
                    }
                    .contextMenu {
                        if process.pid > 1 {
                            Button { _ = PBRuntime.shared().sendSignal(15, toPid: Int32(process.pid)) } label: { Label("Stop (SIGTERM)", systemImage: "stop") }
                            Button { _ = PBRuntime.shared().sendSignal(2, toPid: Int32(process.pid)) } label: { Label("Interrupt (SIGINT)", systemImage: "hand.raised") }
                            Button(role: .destructive) { confirmKill = process } label: { Label("Kill (SIGKILL)", systemImage: "xmark.octagon") }
                        }
                    }
                }
            } footer: {
                Text("Swipe left on a process to stop it. Stop asks it to quit; Kill ends it immediately.")
            }
        }
        .navigationTitle("Processes (\(processes.count))")
        .task {
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .confirmationDialog("Kill \(confirmKill?.name ?? "")?", isPresented: Binding(get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } }), titleVisibility: .visible) {
            Button("Kill", role: .destructive) {
                if let process = confirmKill { _ = PBRuntime.shared().sendSignal(9, toPid: Int32(process.pid)) }
                confirmKill = nil
                reload()
            }
        } message: {
            Text("Unsaved work in this program is lost.")
        }
    }

    private func reload() {
        let raw = PBRuntime.shared().processes().map { (Int($0.pid), Int($0.parentPid), $0.name, $0.zombie) }
        var children: [Int: [(Int, Int, String, Bool)]] = [:]
        for item in raw { children[item.1, default: []].append(item) }
        var rows: [Row] = []
        let pids = Set(raw.map(\.0))
        func visit(_ parent: Int, depth: Int) {
            for item in (children[parent] ?? []).sorted(by: { $0.0 < $1.0 }) {
                rows.append(Row(pid: item.0, parent: item.1, name: item.2, zombie: item.3, depth: depth))
                visit(item.0, depth: depth + 1)
            }
        }
        // Roots: processes whose parent is not in the list.
        for item in raw.sorted(by: { $0.0 < $1.0 }) where !pids.contains(item.1) {
            rows.append(Row(pid: item.0, parent: item.1, name: item.2, zombie: item.3, depth: 0))
            visit(item.0, depth: 1)
        }
        processes = rows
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
            ToolbarItem { ShareLink(item: text) }
        }
        .task {
            while !Task.isCancelled {
                text = PBRuntime.shared().consoleLog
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

    var body: some View {
        let entries = model.journal.entries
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
                if entries.isEmpty {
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
                    .disabled(entries.isEmpty)
            }
        }
        .confirmationDialog("Clear the journal?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Journal", role: .destructive) { model.journal.clear() }
        } message: {
            Text("All \(entries.count) entries are deleted from this device.")
        }
    }
}

/// Export and import of the whole Linux system as .tar.gz.
struct SnapshotsView: View {
    @Environment(AppModel.self) private var model
    @State private var files: [URL] = []
    @State private var working: String?
    @State private var progress: Double = 0
    @State private var error: String?
    @State private var importing = false
    @State private var restoreCandidate: URL?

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
                        ProgressView(value: progress)
                    }
                }
            } footer: {
                Text("A snapshot is the whole Linux system (installed packages, settings, home folder) as a .tar.gz file in Files > Pocketbox > Snapshots. Your ~/projects folder is not included; it already lives in the Files app. For a consistent snapshot, stop running programs first.")
            }
            Section("Saved snapshots") {
                if files.isEmpty { Text("No snapshots yet.").foregroundStyle(.secondary) }
                ForEach(files, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(url.deletingPathExtension().deletingPathExtension().lastPathComponent)
                            Text(Formatting.fileSize(Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.borderless)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { try? FileManager.default.removeItem(at: url); reload() }
                        Button("Restore") { restoreCandidate = url }.tint(.blue)
                    }
                }
            }
        }
        .navigationTitle("Snapshots")
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.gzip, .data]) { result in
            if case .success(let url) = result { importSnapshot(url) }
        }
        .alert("Snapshot failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .confirmationDialog("Restore this snapshot?", isPresented: Binding(get: { restoreCandidate != nil }, set: { if !$0 { restoreCandidate = nil } }), titleVisibility: .visible) {
            Button("Restore on Next Launch", role: .destructive) { if let url = restoreCandidate { scheduleRestore(url) } }
        } message: {
            Text("The current Linux system is replaced when Pocketbox starts again. Your projects are not touched.")
        }
    }

    private func reload() {
        files = ((try? FileManager.default.contentsOfDirectory(at: AppPaths.snapshots, includingPropertiesForKeys: [.creationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".tar.gz") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func createSnapshot() {
        let name = "pocketbox-" + Date().formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted)) + ".tar.gz"
        let target = AppPaths.snapshots.appending(path: name.replacingOccurrences(of: ":", with: ""))
        working = "Creating snapshot"
        progress = 0
        Task.detached(priority: .userInitiated) {
            do {
                try PBRuntime.shared().exportRootDirectory(AppPaths.defaultRoot, toArchive: target) { fraction, _ in
                    Task { @MainActor in progress = fraction }
                }
                await MainActor.run { working = nil; reload() }
            } catch {
                await MainActor.run { working = nil; self.error = error.localizedDescription }
            }
        }
    }

    private func importSnapshot(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let target = AppPaths.snapshots.appending(path: url.lastPathComponent.hasSuffix(".tar.gz") ? url.lastPathComponent : url.lastPathComponent + ".tar.gz")
        do {
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: url, to: target)
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func scheduleRestore(_ url: URL) {
        UserDefaults.standard.set(url.lastPathComponent, forKey: SnapshotRestore.key)
        model.showToast("Close Pocketbox from the app switcher and open it again to restore.", symbol: "arrow.counterclockwise")
    }
}

/// Applies a pending snapshot restore before Linux boots.
nonisolated enum SnapshotRestore {
    static let key = "pocketbox.restoreSnapshot"

    /// Returns an error message if the restore failed (the old system stays).
    static func applyIfPending() -> String? {
        guard let name = UserDefaults.standard.string(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        let archive = AppPaths.snapshots.appending(path: name)
        guard FileManager.default.fileExists(atPath: archive.path) else { return "The snapshot \(name) was not found." }
        do {
            // Imports into a staging folder first; the old system is only replaced on success.
            try PBRuntime.shared().importRootArchive(archive, toDirectory: AppPaths.defaultRoot, progress: nil)
            return nil
        } catch {
            return "Restoring \(name) failed: \(error.localizedDescription)"
        }
    }
}
