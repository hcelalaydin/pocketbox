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
                       readOnly: location.readOnly, isRoot: true) {
                VStack(spacing: 8) {
                    Picker("Location", selection: $location) {
                        ForEach(Location.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if !helpDismissed && location == .projects {
                        HelpCard(title: "Where are my files?",
                                 text: "Everything in Projects is the ~/projects folder in Linux. It also appears in the Files app under On My iPhone > Pocketbox, so you can open, AirDrop or back up your work from anywhere.") {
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
                FolderView(folder: route.url, guestPath: route.guestPath, readOnly: route.readOnly, isRoot: false) { EmptyView() }
            }
        }
        .onAppear(perform: openPendingPath)
        .onChange(of: scene.filesPath) { _, _ in openPendingPath() }
    }

    /// "Show in Files" from a terminal tab.
    private func openPendingPath() {
        guard let guest = scene.filesPath else { return }
        scene.filesPath = nil
        guard model.environment.hostURL(forGuestPath: guest) != nil else { return }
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

struct FileEntry: Identifiable, Hashable {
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

struct FolderView<Header: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(SceneState.self) private var scene
    let folder: URL
    let guestPath: String
    let readOnly: Bool
    let isRoot: Bool
    @ViewBuilder let header: Header

    @State private var entries: [FileEntry] = []
    @State private var query = ""
    @State private var showHidden = false
    @State private var sortByDate = false
    @State private var importing = false
    @State private var newItem: NewItemKind?
    @State private var newName = ""
    @State private var renaming: FileEntry?
    @State private var deleting: FileEntry?
    @State private var previewURL: URL?
    @State private var editing: FileEntry?
    @State private var errorMessage: String?
    @State private var sharing: URL?

    enum NewItemKind: Identifiable { case folder, file; var id: Int { self == .folder ? 0 : 1 } }

    var body: some View {
        List {
            Section { header }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            Section {
                if filtered.isEmpty {
                    Text(query.isEmpty ? "This folder is empty." : "No matches.")
                        .foregroundStyle(.secondary)
                }
                ForEach(filtered) { entry in
                    row(entry)
                }
            } footer: {
                if !readOnly && isRoot {
                    Text("Tip: drag files here on iPad, or use the + menu to import from Files, iCloud Drive or other apps.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(isRoot ? "Files" : folder.lastPathComponent)
        .navigationBarTitleDisplayMode(isRoot ? .large : .inline)
        .searchable(text: $query, prompt: "Filter this folder")
        .refreshable { reload() }
        .onAppear(perform: reload)
        .toolbar { toolbar }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importItems(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !readOnly else { return false }
            importItems(urls)
            return true
        }
        .quickLookPreview($previewURL)
        .sheet(item: $editing) { entry in
            FileEditorView(url: entry.url, readOnly: readOnly)
        }
        .sheet(item: Binding(get: { sharing.map(ShareURL.init) }, set: { sharing = $0?.url })) { item in
            ShareSheet(items: [item.url])
        }
        .alert(newItem == .folder ? "New Folder" : "New File", isPresented: Binding(get: { newItem != nil }, set: { if !$0 { newItem = nil } })) {
            TextField("Name", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Create") { createItem() }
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
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private var filtered: [FileEntry] {
        entries.filter { entry in
            (showHidden || !entry.name.hasPrefix(".")) &&
            (query.isEmpty || entry.name.localizedCaseInsensitiveContains(query))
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
        Group {
            if entry.isDirectory {
                NavigationLink(value: FolderRoute(url: entry.url, guestPath: childGuestPath(entry), readOnly: readOnly)) { content }
            } else {
                Button { open(entry) } label: { content }
                    .foregroundStyle(.primary)
            }
        }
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
        Button { UIPasteboard.general.string = childGuestPath(entry) } label: { Label("Copy Linux Path", systemImage: "doc.on.doc") }
        if entry.isDirectory {
            Button { model.newTab(directory: childGuestPath(entry), in: scene) } label: { Label("Open Terminal Here", systemImage: "apple.terminal") }
        } else {
            if entry.isTextLike {
                Button { editing = entry } label: { Label(readOnly ? "View" : "Edit", systemImage: "pencil") }
            }
            Button { previewURL = entry.url } label: { Label("Quick Look", systemImage: "eye") }
        }
        if !readOnly {
            if ["zip", "gz", "tgz", "tar", "xz"].contains(entry.url.pathExtension.lowercased()) {
                Button { extract(entry) } label: { Label("Extract Here", systemImage: "archivebox") }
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
                    Button { newName = ""; newItem = .file } label: { Label("New File", systemImage: "doc.badge.plus") }
                    Button { newName = ""; newItem = .folder } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    Button { importing = true } label: { Label("Import…", systemImage: "square.and.arrow.down") }
                } label: { Label("Add", systemImage: "plus") }
            }
            Menu {
                Button { model.newTab(directory: guestPath, in: scene) } label: { Label("Open Terminal Here", systemImage: "apple.terminal") }
                Toggle(isOn: $showHidden) { Label("Show Hidden Files", systemImage: "eye") }
                Toggle(isOn: $sortByDate) { Label("Sort by Date", systemImage: "calendar") }
                    .onChange(of: sortByDate) { _, _ in reload() }
                if !readOnly {
                    Button { sharing = zip(folder) } label: { Label("Share Folder as Zip", systemImage: "doc.zipper") }
                }
            } label: { Label("Options", systemImage: "ellipsis.circle") }
        }
    }

    // MARK: Operations

    private func childGuestPath(_ entry: FileEntry) -> String {
        (guestPath == "/" ? "" : guestPath) + "/" + entry.name
    }

    private func reload() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        var result = urls.map { url -> FileEntry in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return FileEntry(url: url, isDirectory: values?.isDirectory ?? false, isSymlink: values?.isSymbolicLink ?? false,
                             size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate)
        }
        result.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            if sortByDate { return (a.modified ?? .distantPast) > (b.modified ?? .distantPast) }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        entries = result
    }

    private func open(_ entry: FileEntry) {
        guard allowsAccess(entry) else { return }
        if entry.isTextLike { editing = entry } else { previewURL = entry.url }
    }

    /// Links in Projects may come from Linux and point at other app data; only
    /// follow those that stay inside Projects.
    private func allowsAccess(_ entry: FileEntry) -> Bool {
        guard entry.isSymlink, !readOnly else { return true }
        if AppPaths.isInside(entry.url, root: AppPaths.projects) { return true }
        model.showToast("This link points outside Projects, so Pocketbox does not open it.", symbol: "lock")
        return false
    }

    private func share(_ entry: FileEntry) {
        guard allowsAccess(entry) else { return }
        sharing = entry.isDirectory ? zip(entry.url) : entry.url
    }

    /// Zips a folder using the system's file coordinator (no extra libraries).
    private func zip(_ url: URL) -> URL? {
        var result: URL?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .forUploading, error: &coordinatorError) { zipped in
            let target = FileManager.default.temporaryDirectory.appending(path: url.lastPathComponent + ".zip")
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: zipped, to: target)
            result = target
        }
        if let coordinatorError { errorMessage = coordinatorError.localizedDescription }
        return result
    }

    private func importItems(_ urls: [URL]) {
        var failures: [String] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let target = uniqueURL(folder.appending(path: url.lastPathComponent))
            do { try FileManager.default.copyItem(at: url, to: target) } catch { failures.append(url.lastPathComponent) }
        }
        reload()
        if failures.isEmpty {
            model.showToast("Imported \(urls.count) item\(urls.count == 1 ? "" : "s")", symbol: "square.and.arrow.down")
        } else {
            errorMessage = "Could not import: \(failures.joined(separator: ", "))"
        }
    }

    private func uniqueURL(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for i in 2...999 {
            let candidate = url.deletingLastPathComponent().appending(path: ext.isEmpty ? "\(base) \(i)" : "\(base) \(i).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    private static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    private func createItem() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard Self.isValidName(name) else { errorMessage = "Names cannot be empty or contain /."; return }
        let target = folder.appending(path: name)
        do {
            if newItem == .folder {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            } else {
                guard !FileManager.default.fileExists(atPath: target.path) else { errorMessage = "\(name) already exists."; return }
                try Data().write(to: target)
            }
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func renameItem() {
        guard let entry = renaming else { return }
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard Self.isValidName(name) else { errorMessage = "Names cannot be empty or contain /."; return }
        do {
            try FileManager.default.moveItem(at: entry.url, to: entry.url.deletingLastPathComponent().appending(path: name))
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func duplicate(_ entry: FileEntry) {
        do {
            try FileManager.default.copyItem(at: entry.url, to: uniqueURL(entry.url))
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func deleteItem() {
        guard let entry = deleting else { return }
        do {
            try FileManager.default.removeItem(at: entry.url)
            reload()
        } catch { errorMessage = error.localizedDescription }
    }

    private func extract(_ entry: FileEntry) {
        let name = Formatting.shellQuote(entry.name)
        let command: String
        switch entry.url.pathExtension.lowercased() {
        case "zip": command = "unzip -o \(name)"
        default: command = "tar -xf \(name)"
        }
        model.runInNewTab(command, title: "Extract \(entry.name)", directory: guestPath, in: scene)
    }
}

private struct ShareURL: Identifiable {
    let url: URL
    var id: URL { url }
}
