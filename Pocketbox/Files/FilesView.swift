import Darwin
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook

/// Files tab. "Projects" is the real ~/projects folder (also in the Files
/// app); "Linux home" and "Whole system" are read-only views of the Linux
/// filesystem, because changes there must go through Linux to stay consistent.
struct FilesView: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    @State private var location: Location = .projects
    @State private var path = NavigationPath()
    @AppStorage("help.files.dismissed") private var helpDismissed = false

    enum Location: String, CaseIterable, Identifiable {
        case projects, home, system
        var id: String { rawValue }
        var title: String {
            switch self {
            case .projects: "Projects"
            case .home: "Linux home"
            case .system: "Whole system"
            }
        }
        var url: URL {
            switch self {
            case .projects: AppPaths.projects
            case .home: AppPaths.defaultRootData.appending(path: "root", directoryHint: .isDirectory)
            case .system: AppPaths.defaultRootData
            }
        }
        var guestRoot: String {
            switch self {
            case .projects: LinuxEnvironment.projectsMountPoint
            case .home: "/root"
            case .system: ""
            }
        }
        var readOnly: Bool { self != .projects }
    }

    var body: some View {
        NavigationStack(path: $path) {
            FolderView(folder: location.url, guestPath: location.guestRoot.isEmpty ? "/" : location.guestRoot,
                       readOnly: location.readOnly, isRoot: true, isProjectsRoot: location == .projects, path: $path) {
                VStack(spacing: 8) {
                    Picker("Location", selection: $location) {
                        ForEach(Location.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if !helpDismissed && location == .projects {
                        let device = UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"
                        HelpCard(title: "Where are my files?",
                                 text: "Everything in Projects is the ~/projects folder in Linux. It also appears in the Files app under \(device) > Pocketbox, so you can open, AirDrop or back up your work from anywhere.") {
                            helpDismissed = true
                        }
                    }
                    if location.readOnly {
                        Label("Read-only view. Change these files from the terminal.", systemImage: "lock")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .id(location)
            .navigationDestination(for: FolderRoute.self) { route in
                FolderView(folder: route.url, guestPath: route.guestPath, readOnly: route.readOnly,
                           isRoot: false, isProjectsRoot: false, path: $path) { EmptyView() }
            }
        }
        .onAppear(perform: openPendingPath)
        .onChange(of: scene.filesPath) { _, _ in openPendingPath() }
    }

    /// "Show in Files" from a terminal tab.
    private func openPendingPath() {
        guard let guest = scene.filesPath else { return }
        scene.filesPath = nil
        guard let host = model.environment.hostURL(forGuestPath: guest),
              let fd = try? ContainedFile(host, in: AppPaths.projects).openDirectory() else { return }
        close(fd)
        location = .projects
        var route = NavigationPath()
        let relative = guest.dropFirst(LinuxEnvironment.projectsMountPoint.count).split(separator: "/")
        var url = AppPaths.projects
        var guestPath = LinuxEnvironment.projectsMountPoint
        for component in relative {
            url = url.appending(path: String(component), directoryHint: .isDirectory)
            guestPath += "/" + component
            route.append(FolderRoute(url: url, guestPath: guestPath, readOnly: false))
        }
        DispatchQueue.main.async { path = route }
    }
}

struct FolderRoute: Hashable {
    let url: URL
    let guestPath: String
    let readOnly: Bool
}

nonisolated struct FileEntry: Identifiable, Hashable, Sendable {
    let url: URL
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int64
    let modified: Date?
    var id: URL { url }
    var name: String { url.lastPathComponent }

    var symbol: String {
        if isDirectory { return "folder.fill" }
        if isSymlink { return "arrowshape.turn.up.right" }
        switch url.pathExtension.lowercased() {
        case "js", "ts", "jsx", "tsx", "py", "go", "rs", "c", "h", "swift", "java", "rb", "php", "sh", "json", "yml", "yaml", "toml", "css", "scss":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt", "log": return "doc.text"
        case "html", "htm": return "globe"
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": return "photo"
        case "pdf": return "doc.richtext"
        case "zip", "gz", "tgz", "xz", "zst", "tar": return "doc.zipper"
        default: return "doc"
        }
    }

    var isTextLike: Bool {
        let ext = url.pathExtension.lowercased()
        let known: Set<String> = ["txt", "md", "markdown", "js", "mjs", "cjs", "ts", "jsx", "tsx", "json", "py", "go", "rs", "c", "h",
                                  "cpp", "hpp", "swift", "java", "kt", "rb", "php", "sh", "bash", "zsh", "yml", "yaml", "toml",
                                  "ini", "cfg", "conf", "css", "scss", "html", "htm", "xml", "svg", "env", "gitignore", "lock",
                                  "sql", "csv", "log", "vue", "svelte", "astro", "dockerfile", "makefile", "mod", "sum"]
        if known.contains(ext) { return true }
        if ext.isEmpty || name.hasPrefix(".") { return size < 512 * 1024 }
        return false
    }
}

private nonisolated struct FolderSnapshot: Sendable {
    let entries: [FileEntry]
    let projects: [DetectedProject]
    let errorMessage: String?

    static func load(
        folder: URL,
        accessRoot: URL,
        guestPath: String,
        isProjectsRoot: Bool,
        includeHidden: Bool
    ) -> FolderSnapshot {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let entries: [FileEntry]
        let errorMessage: String?
        do {
            let base = try ContainedFile(folder, in: accessRoot).url
            entries = try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: keys).map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return FileEntry(
                    url: folder.appending(component: url.lastPathComponent),
                    isDirectory: values?.isDirectory ?? false,
                    isSymlink: values?.isSymbolicLink ?? false,
                    size: Int64(values?.fileSize ?? 0),
                    modified: values?.contentModificationDate
                )
            }
            errorMessage = nil
        } catch {
            entries = []
            errorMessage = (error as? POSIXError)?.code == .ENOENT ? nil : error.localizedDescription
        }
        let projects = isProjectsRoot
            ? ProjectDetector.scan(in: folder, guestRoot: guestPath, includeHidden: includeHidden)
            : []
        return FolderSnapshot(entries: entries, projects: projects, errorMessage: errorMessage)
    }
}

struct FolderView<Header: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    let folder: URL
    let guestPath: String
    let readOnly: Bool
    let isRoot: Bool
    let isProjectsRoot: Bool
    @Binding var path: NavigationPath
    @ViewBuilder let header: Header

    @State private var entries: [FileEntry] = []
    @State private var projects: [DetectedProject] = []
    @State private var query = ""
    @AppStorage("files.showHidden") private var showHidden = false
    @AppStorage("files.sortByDate") private var sortByDate = false
    @State private var importing = false
    @State private var newItem: NewItemKind?
    @State private var newName = ""
    @State private var renaming: FileEntry?
    @State private var deleting: FileEntry?
    @State private var extracting: FileEntry?
    @State private var preview: PreparedFile?
    @State private var editing: FileEntry?
    @State private var errorMessage: String?
    @State private var sharing: PreparedFile?
    @State private var showingShare = false
    @State private var progress: WorkProgress?
    @State private var reloadTask: Task<Void, Never>?
    @State private var reloadGeneration = 0

    private enum NewItemKind { case folder, file }
    private enum Presentation { case quickLook, share, zip }

    private struct WorkProgress {
        let title: String
        var completed = 0
        var total = 0
    }

    private var accessRoot: URL { readOnly ? AppPaths.defaultRootData : AppPaths.projects }

    var body: some View {
        presentedFolder
        .alert(newItem == .folder ? "New Folder" : "New File", isPresented: Binding(
            get: { newItem != nil }, set: { if !$0 { newItem = nil } }
        ), presenting: newItem) { kind in
            TextField("Name", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Create") { createItem(kind) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Rename") { renameItem() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteItem() }
        } message: {
            Text(deleting?.isDirectory == true ? "The folder and everything in it is deleted. This cannot be undone." : "This cannot be undone.")
        }
        .confirmationDialog("Extract Here?", isPresented: Binding(
            get: { extracting != nil }, set: { if !$0 { extracting = nil } }
        ), titleVisibility: .visible, presenting: extracting) { entry in
            Button("Keep Existing Files") { extract(entry, replacing: false) }
            Button("Replace Existing Files", role: .destructive) { extract(entry, replacing: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Choose what to do if files with the same names already exist.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private var presentedFolder: some View {
        folderList
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): importItems(urls)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !readOnly, progress == nil, !urls.isEmpty else { return false }
            importItems(urls)
            return true
        }
        .quickLookPreview(Binding(get: { preview?.url }, set: { if $0 == nil { preview = nil } }))
        .sheet(item: Binding(get: { newItem == nil ? editing : nil }, set: { editing = $0 }), onDismiss: reload) { entry in
            FileEditorView(url: entry.url, root: accessRoot, readOnly: readOnly)
        }
        .sheet(isPresented: $showingShare, onDismiss: { sharing = nil }) {
            if let sharing { ShareSheet(items: [sharing.url]) }
        }
    }

    private var folderList: some View {
        let visibleEntries = filtered
        let visibleProjects = isProjectsRoot ? ProjectDetector.filter(projects, query: query) : []
        let visibility = ProjectDetector.sectionVisibility(
            isProjectsRoot: isProjectsRoot,
            query: query,
            projectCount: visibleProjects.count,
            entryCount: visibleEntries.count
        )
        return List {
            if isRoot {
                Section { header }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            }
            if visibility.showProjects {
                ProjectsHomeSection(
                    projects: visibleProjects,
                    onOpenFolder: openProjectFolder,
                    onOpenTerminal: { openTerminal(in: $0.url, guestDirectory: $0.guestPath) },
                    onStartClaude: { runProjectCommand(ProjectDetector.claudeCommand, title: "Claude · \($0.name)", in: $0) },
                    onRunDevServer: { project, command in
                        runProjectCommand(command, title: "\(project.name) server", in: project)
                    },
                    onNewFolder: startNewFolder
                )
            }
            if visibility.showFiles {
                Section {
                    if visibleEntries.isEmpty {
                        emptyState.listRowBackground(Color.clear)
                    }
                    ForEach(visibleEntries) { row($0) }
                } footer: {
                    if !readOnly && isRoot {
                        Text("Tip: drag files here on iPad, or use the + menu to import from Files, iCloud Drive or other apps.")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(progress != nil)
        .overlay {
            if let progress { progressOverlay(progress) }
        }
        .navigationTitle(isRoot ? "Files" : folder.lastPathComponent)
        .navigationBarTitleDisplayMode(isRoot ? .large : .inline)
        .searchable(text: $query, prompt: "Filter this folder")
        .refreshable { await performReload() }
        .onAppear(perform: reload)
        .onDisappear { reloadTask?.cancel() }
        .onChange(of: showHidden) { _, _ in
            if isProjectsRoot { reload() }
        }
        .toolbar { toolbar }
    }

    private func progressOverlay(_ progress: WorkProgress) -> some View {
        VStack(spacing: 6) {
            if progress.total > 1 {
                let fraction = Double(progress.completed) / Double(progress.total)
                Text(progress.title)
                ProgressView(value: fraction).frame(width: 180)
            } else {
                ProgressView(progress.title)
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var emptyState: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            ContentUnavailableView.search(text: trimmedQuery)
        } else {
            ContentUnavailableView {
                Label(entries.isEmpty ? "This Folder Is Empty" : "No Visible Files", systemImage: "folder")
            } actions: {
                if !readOnly {
                    Button("New File", action: startNewFile).buttonStyle(.borderedProminent)
                    Button("Import…") { importing = true }.buttonStyle(.bordered)
                }
            }
        }
    }

    private var filtered: [FileEntry] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            (showHidden || !entry.name.hasPrefix(".")) &&
            (trimmedQuery.isEmpty || entry.name.localizedCaseInsensitiveContains(trimmedQuery))
        }.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            if sortByDate, a.modified != b.modified { return (a.modified ?? .distantPast) > (b.modified ?? .distantPast) }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    @ViewBuilder
    private func row(_ entry: FileEntry) -> some View {
        let content = HStack(spacing: 12) {
            Image(systemName: entry.symbol)
                .foregroundStyle(entry.isDirectory ? Color.accentColor : .secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(1)
                HStack(spacing: 6) {
                    if !entry.isDirectory { Text(Formatting.fileSize(entry.size)) }
                    if let modified = entry.modified { Text(modified, format: .relative(presentation: .named)) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        Button { open(entry) } label: {
            HStack {
                content
                Spacer()
                if entry.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .contextMenu { menu(for: entry) }
        .swipeActions(edge: .trailing) {
            if !readOnly {
                Button("Delete", role: .destructive) { deleting = entry }
                Button("Rename") { newName = entry.name; renaming = entry }.tint(.blue)
            }
        }
        .swipeActions(edge: .leading) {
            Button { share(entry) } label: { Label("Share", systemImage: "square.and.arrow.up") }.tint(.green)
        }
    }

    @ViewBuilder
    private func menu(for entry: FileEntry) -> some View {
        Button { share(entry) } label: { Label(entry.isDirectory ? "Share as Zip" : "Share", systemImage: "square.and.arrow.up") }
        Button {
            if checked(entry.url) != nil { UIPasteboard.general.string = childGuestPath(entry) }
        } label: { Label("Copy Linux Path", systemImage: "doc.on.doc") }
        if entry.isDirectory {
            Button { openTerminal(in: entry.url, guestDirectory: childGuestPath(entry)) } label: {
                Label("Open Terminal Here", systemImage: "apple.terminal")
            }
        } else {
            Button {
                if checked(entry.url) != nil { editing = entry }
            } label: {
                Label(readOnly ? "View as Text" : "Edit as Text", systemImage: readOnly ? "doc.text" : "pencil")
            }
            Button { prepare(entry.url, for: .quickLook) } label: { Label("Quick Look", systemImage: "eye") }
        }
        if !readOnly {
            if !entry.isDirectory && ["zip", "gz", "tgz", "tar", "xz"].contains(entry.url.pathExtension.lowercased()) {
                Button {
                    if checked(entry.url) != nil { extracting = entry }
                } label: { Label("Extract Here", systemImage: "archivebox") }
            }
            Button { newName = entry.name; renaming = entry } label: { Label("Rename", systemImage: "character.cursor.ibeam") }
            Button { duplicate(entry) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Divider()
            Button(role: .destructive) { deleting = entry } label: { Label("Delete", systemImage: "trash") }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !readOnly {
                Menu {
                    Button(action: startNewFile) { Label("New File", systemImage: "doc.badge.plus") }
                    Button(action: startNewFolder) { Label("New Folder", systemImage: "folder.badge.plus") }
                    Button { importing = true } label: { Label("Import…", systemImage: "square.and.arrow.down") }
                } label: { Label("Add", systemImage: "plus") }
                .disabled(progress != nil)
            }
            Menu {
                Button { openTerminal(in: folder, guestDirectory: guestPath) } label: {
                    Label("Open Terminal Here", systemImage: "apple.terminal")
                }
                Toggle(isOn: $showHidden) { Label("Show Hidden Files", systemImage: "eye") }
                Toggle(isOn: $sortByDate) { Label("Sort by Date", systemImage: "calendar") }
                if !readOnly {
                    Button { prepare(folder, for: .zip) } label: { Label("Share Folder as Zip", systemImage: "doc.zipper") }
                }
            } label: { Label("Options", systemImage: "ellipsis.circle") }
            .disabled(progress != nil)
        }
    }

    // MARK: Operations

    private func childGuestPath(_ entry: FileEntry) -> String {
        (guestPath == "/" ? "" : guestPath) + "/" + entry.name
    }

    private func reload() {
        reloadTask = startReload()
    }

    private func performReload() async {
        let task = startReload()
        reloadTask = task
        await task.value
    }

    private func startReload() -> Task<Void, Never> {
        reloadTask?.cancel()
        reloadGeneration += 1
        let generation = reloadGeneration
        let folder = self.folder
        let accessRoot = self.accessRoot
        let guestPath = self.guestPath
        let isProjectsRoot = self.isProjectsRoot
        let includeHidden = self.showHidden

        return Task {
            let snapshot = await Task.detached(priority: .userInitiated) {
                FolderSnapshot.load(
                    folder: folder,
                    accessRoot: accessRoot,
                    guestPath: guestPath,
                    isProjectsRoot: isProjectsRoot,
                    includeHidden: includeHidden
                )
            }.value
            guard !Task.isCancelled, reloadGeneration == generation else { return }
            entries = snapshot.entries
            projects = snapshot.projects
            if let message = snapshot.errorMessage {
                errorMessage = message
            }
        }
    }

    private func open(_ entry: FileEntry) {
        guard let target = checked(entry.url) else { return }
        if (try? target.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            path.append(FolderRoute(url: entry.url, guestPath: childGuestPath(entry), readOnly: readOnly))
        } else if entry.isTextLike {
            editing = entry
        } else {
            prepare(entry.url, for: .quickLook)
        }
    }

    private func checked(_ url: URL) -> ContainedFile? {
        do { return try ContainedFile(url, in: accessRoot) }
        catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func openTerminal(in url: URL, guestDirectory: String) {
        guard let target = checked(url) else { return }
        do {
            let fd = try target.openDirectory()
            close(fd)
            model.newTab(directory: guestDirectory, in: scene)
        } catch { errorMessage = error.localizedDescription }
    }

    private func openProjectFolder(_ project: DetectedProject) {
        guard let target = checked(project.url) else { return }
        do {
            let fd = try target.openDirectory()
            close(fd)
            path.append(FolderRoute(url: project.url, guestPath: project.guestPath, readOnly: readOnly))
        } catch { errorMessage = error.localizedDescription }
    }

    private func runProjectCommand(_ command: String, title: String, in project: DetectedProject) {
        guard let target = checked(project.url) else { return }
        do {
            let fd = try target.openDirectory()
            close(fd)
            model.runInNewTab(command, title: title, directory: project.guestPath, in: scene)
        } catch { errorMessage = error.localizedDescription }
    }

    private func share(_ entry: FileEntry) {
        prepare(entry.url, for: entry.isDirectory ? .zip : .share)
    }

    private func prepare(_ source: URL, for presentation: Presentation) {
        guard progress == nil else { return }
        let root = accessRoot
        let zip = presentation == .zip
        progress = WorkProgress(title: zip ? "Creating ZIP…" : "Preparing file…")
        Task {
            defer { progress = nil }
            do {
                let file = try await Task.detached(priority: .userInitiated) { try FilesTransfer.prepare(source, in: root, zip: zip) }.value
                if presentation == .quickLook { preview = file }
                else {
                    sharing = file
                    showingShare = true
                }
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func importItems(_ urls: [URL]) {
        guard !readOnly, progress == nil, !urls.isEmpty, checked(folder) != nil else { return }
        let destination = folder
        let root = accessRoot
        progress = WorkProgress(title: "Importing…", total: urls.count)
        Task {
            defer { progress = nil }
            var failures: [String] = []
            for url in urls {
                do {
                    try await Task.detached(priority: .userInitiated) { try FilesTransfer.importItem(url, into: destination, in: root) }.value
                } catch {
                    failures.append("Could not import \(url.lastPathComponent). \(error.localizedDescription)")
                }
                progress?.completed += 1
            }
            await performReload()
            if failures.isEmpty {
                model.showToast("Imported \(urls.count) item\(urls.count == 1 ? "" : "s")", symbol: "square.and.arrow.down")
            } else { errorMessage = failures.joined(separator: "\n") }
        }
    }

    private func startNewFile() {
        newName = ""
        newItem = .file
    }

    private func startNewFolder() {
        newName = ""
        newItem = .folder
    }

    private func createItem(_ kind: NewItemKind) {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard ContainedFile.isValidName(name) else { errorMessage = "Names cannot be empty or contain /."; return }
        do {
            let directory = try ContainedFile(folder, in: accessRoot).openDirectory()
            defer { close(directory) }
            if kind == .folder {
                guard mkdirat(directory, name, 0o777) == 0 else { throw ContainedFile.posixError() }
            } else {
                let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o666)
                guard fd >= 0 else { throw ContainedFile.posixError() }
                close(fd)
                editing = FileEntry(url: folder.appending(component: name), isDirectory: false, isSymlink: false,
                                    size: 0, modified: Date())
            }
            reload()
        } catch let error as POSIXError where error.code == .EEXIST {
            errorMessage = "\(name) already exists."
        } catch { errorMessage = error.localizedDescription }
    }

    private func renameItem() {
        guard let entry = renaming else { return }
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard ContainedFile.isValidName(name) else { errorMessage = "Names cannot be empty or contain /."; return }
        do {
            try ContainedFile(folder, in: accessRoot).renameEntry(entry.name, to: name)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func duplicate(_ entry: FileEntry) {
        guard progress == nil else { return }
        let source = entry.url
        let root = accessRoot
        progress = WorkProgress(title: "Duplicating…")
        Task {
            defer { progress = nil }
            do {
                try await Task.detached(priority: .userInitiated) { try FilesTransfer.duplicate(source, in: root) }.value
                await performReload()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func deleteItem() {
        guard let entry = deleting else { return }
        do {
            try ContainedFile(folder, in: accessRoot).deleteEntry(entry.name)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func extract(_ entry: FileEntry, replacing: Bool) {
        guard checked(folder) != nil, let archive = checked(entry.url) else { return }
        do {
            let directory = try archive.openParentDirectory()
            defer { close(directory) }
            let fd = try archive.openRegularFile(in: directory)
            close(fd)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        let command = ArchiveExtraction.command(for: entry.name, replacing: replacing)
        model.runInNewTab(command, title: "Extract \(entry.name)", directory: guestPath, in: scene)
    }
}
