import Darwin
import Foundation

/// A detected stack for a project folder in `~/projects`.
nonisolated enum ProjectStack: Hashable, Sendable {
    case node(devScript: String?)
    case python
    case rust
    case go
    case staticSite

    var badgeText: String {
        switch self {
        case .node(let devScript):
            if let devScript { return "Node · \(devScript)" }
            return "Node"
        case .python: return "Python"
        case .rust: return "Rust"
        case .go: return "Go"
        case .staticSite: return "Static"
        }
    }

    var symbol: String {
        switch self {
        case .node: "shippingbox"
        case .python: "chevron.left.forwardslash.chevron.right"
        case .rust: "gearshape.2"
        case .go: "bolt"
        case .staticSite: "globe"
        }
    }
}

/// Summary of a top-level folder inside `~/projects`, read directly on the host without Linux.
nonisolated struct DetectedProject: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let guestPath: String
    let stack: ProjectStack?
    let devCommand: String?
    let gitBranch: String?
    let modified: Date?

    var id: URL { url }
}

/// Pure host-side project detector for folders under `~/projects`.
nonisolated enum ProjectDetector {
    static let claudeCommand = "claude"
    static let maxPackageJSONBytes = 256 * 1024
    static let maxGitHeadBytes = 4 * 1024
    static let ignoredHiddenFolders: Set<String> = [".attachments", ".Trash"]

    private static let nodeDevScriptPriority = ["dev", "serve", "start"]

    private static let alwaysDevServerTools: Set<String> = [
        "http-server",
        "live-server",
        "static-server",
        "webpack-dev-server",
        "web-dev-server",
        "wds",
        "browser-sync",
        "serve",
        "sirv",
        "sirv-cli",
        "remix-serve",
        "start-storybook",
        "miniserve",
        "reload",
    ]

    private static let devServerSubcommands: [String: Set<String>] = [
        "next": ["dev"],
        "nuxi": ["dev", "preview"],
        "astro": ["dev", "preview"],
        "webpack": ["serve"],
        "rspack": ["serve"],
        "rsbuild": ["dev", "preview"],
        "react-scripts": ["start"],
        "vue-cli-service": ["serve"],
        "ng": ["serve"],
        "gatsby": ["develop", "serve"],
        "remix": ["dev"],
        "svelte-kit": ["dev", "preview"],
        "sveltekit": ["dev", "preview"],
        "vitepress": ["dev", "preview"],
        "docusaurus": ["start", "serve"],
        "storybook": ["dev"],
        "docsify": ["serve"],
        "snowpack": ["dev"],
        "quasar": ["dev"],
        "wrangler": ["dev"],
        "vercel": ["dev"],
        "netlify": ["dev"],
        "solid-start": ["dev"],
        "vinxi": ["dev"],
        "farm": ["start", "dev"],
        "expo": ["start"],
        "sanity": ["dev"],
        "strapi": ["develop"],
        "gridsome": ["develop"],
        "hugo": ["server"],
        "jekyll": ["serve"],
    ]

    nonisolated struct SectionVisibility: Equatable, Sendable {
        let showProjects: Bool
        let showFiles: Bool
        let showNoResults: Bool
    }

    /// Scans top-level project directories in `root`, newest modified first.
    /// Hidden user folders are included only when `includeHidden` is true; internal folders like `.attachments` are always skipped.
    static func scan(
        in root: URL,
        guestRoot: String = LinuxEnvironment.projectsMountPoint,
        includeHidden: Bool = false
    ) -> [DetectedProject] {
        guard let base = try? ContainedFile(root, in: root).url else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: base,
            includingPropertiesForKeys: keys
        ) else { return [] }

        var projects: [DetectedProject] = []
        for item in items {
            if Task.isCancelled { return [] }
            let name = item.lastPathComponent
            if name.hasPrefix(".") {
                guard includeHidden, !ignoredHiddenFolders.contains(name) else { continue }
            }
            guard ContainedFile.isValidName(name) else { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }

            let folderURL = root.appending(component: name, directoryHint: .isDirectory)
            // Verify each candidate stays inside root and is a real directory (not an escaping symlink).
            guard let contained = try? ContainedFile(folderURL, in: root),
                  let fd = try? contained.openDirectory() else { continue }
            close(fd)

            let guestPath = (guestRoot == "/" ? "" : guestRoot) + "/" + name
            projects.append(inspect(
                folder: folderURL,
                in: root,
                guestPath: guestPath,
                modified: values?.contentModificationDate
            ))
        }

        return projects.sorted { a, b in
            if a.modified != b.modified {
                return (a.modified ?? .distantPast) > (b.modified ?? .distantPast)
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Inspects a single project folder inside `root` for stack markers, dev command and git branch.
    static func inspect(folder: URL, in root: URL, guestPath: String, modified: Date? = nil) -> DetectedProject {
        let (stack, devCommand) = detectStackAndDevCommand(in: folder, root: root)
        let gitBranch = detectGitBranch(in: folder, root: root)
        return DetectedProject(
            url: folder,
            name: folder.lastPathComponent,
            guestPath: guestPath,
            stack: stack,
            devCommand: devCommand,
            gitBranch: gitBranch,
            modified: modified
        )
    }

    /// Filters detected projects by folder name, stack badge or git branch.
    static func filter(_ projects: [DetectedProject], query: String) -> [DetectedProject] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return projects }
        return projects.filter { project in
            project.name.localizedCaseInsensitiveContains(trimmed) ||
            (project.stack?.badgeText.localizedCaseInsensitiveContains(trimmed) ?? false) ||
            (project.gitBranch?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }

    /// Decides which sections and empty state to display in Files while filtering.
    static func sectionVisibility(
        isProjectsRoot: Bool,
        query: String,
        projectCount: Int,
        entryCount: Int
    ) -> SectionVisibility {
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showProjects = isProjectsRoot && (!hasQuery || projectCount > 0)
        let showFiles = !hasQuery || entryCount > 0 || !showProjects
        let showNoResults = hasQuery && entryCount == 0 && !showProjects
        return SectionVisibility(showProjects: showProjects, showFiles: showFiles, showNoResults: showNoResults)
    }

    /// Picks the best dev-server script name from a `package.json` payload.
    /// Only selects a script whose command looks like a development or static web server.
    static func detectNodeDevScript(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: Any] else { return nil }
        for candidate in nodeDevScriptPriority {
            if let value = scripts[candidate] as? String,
               isDevServerScript(value) {
                return candidate
            }
        }
        return nil
    }

    /// Returns true when an npm script command clearly launches a development or static web server.
    static func isDevServerScript(_ command: String) -> Bool {
        for segment in splitShellSegments(command) {
            if isDevServerSegment(segment) {
                return true
            }
        }
        return false
    }

    /// Loopback-only static server command that prefers BusyBox `httpd` (installed by the Static website recipe),
    /// falls back to a restricted `python3` handler, never serves dotfiles or symlinks, and prints setup guidance if neither exists.
    static func staticServerCommand(documentRoot: String = ".") -> String {
        let quotedRoot = Formatting.shellQuote(documentRoot)
        return #"""
        (
        docroot=\#(quotedRoot)
        if [ ! -d "$docroot" ] || [ -L "$docroot" ]; then
          printf 'Cannot start static server: folder %s was not found.\n' "$docroot" >&2
          exit 1
        fi
        if command -v httpd >/dev/null 2>&1; then
          cd "$docroot" || exit 1
          src=$(pwd -P)
          stage=$(mktemp -d) || exit 1
          trap 'rm -rf "$stage"' EXIT INT TERM
          find . \( -name '.*' ! -name '.' -prune \) -o \( -type d ! -name '.' -o -type f \) -exec sh -c '
            src=$1; stage=$2; shift 2
            for p do
              rel=${p#./}
              [ -L "$p" ] && continue
              if [ -d "$p" ]; then
                mkdir -p "$stage/$rel"
              elif [ -f "$p" ]; then
                case "$rel" in */*) mkdir -p "$stage/${rel%/*}" ;; esac
                ln -s "$src/$rel" "$stage/$rel"
              fi
            done
          ' _ "$src" "$stage" {} +
          printf 'Serving %s at http://127.0.0.1:8080 (loopback only, dotfiles hidden; Ctrl-C to stop)\n' "$src"
          httpd -f -v -p 127.0.0.1:8080 -h "$stage"
        elif command -v python3 >/dev/null 2>&1; then
          cd "$docroot" || exit 1
          python3 -c '
        import http.server, os, urllib.parse
        root = os.path.realpath(os.getcwd())
        class SafeHandler(http.server.SimpleHTTPRequestHandler):
            def __init__(self, *a, **kw):
                super().__init__(*a, directory=root, **kw)
            def _is_hidden(self, req_path):
                clean = urllib.parse.unquote(req_path.split("?", 1)[0].split("#", 1)[0])
                parts = [p for p in clean.replace("\\", "/").split("/") if p]
                return any(p.startswith(".") for p in parts)
            def _is_safe(self, p):
                norm = os.path.normpath(p)
                real = os.path.realpath(norm)
                if real != norm:
                    return False
                if real != root and not real.startswith(root + os.sep):
                    return False
                if real == root:
                    return True
                rel = os.path.relpath(real, root)
                return not any(part.startswith(".") for part in rel.split(os.sep))
            def send_head(self):
                if self._is_hidden(self.path):
                    self.send_error(404)
                    return None
                p = self.translate_path(self.path)
                if not self._is_safe(p):
                    self.send_error(404)
                    return None
                if os.path.isdir(p):
                    for idx in ("index.html", "index.htm"):
                        cand = os.path.join(p, idx)
                        if os.path.lexists(cand) and not self._is_safe(cand):
                            self.send_error(404)
                            return None
                return super().send_head()
            def list_directory(self, path):
                self.send_error(403, "Directory listing disabled")
                return None
        print(f"Serving {root} at http://127.0.0.1:8080 (loopback only, dotfiles hidden; Ctrl-C to stop)", flush=True)
        try:
            http.server.ThreadingHTTPServer(("127.0.0.1", 8080), SafeHandler).serve_forever()
        except KeyboardInterrupt:
            pass
        '
        else
          printf 'No static web server is installed yet.\nRun the Static website recipe in the Recipes tab, or install BusyBox httpd:\n  apk add busybox-extras\n' >&2
          exit 1
        fi
        )
        """#
    }

    /// Parses `.git/HEAD` text into a branch name, tag name, or 7-character detached SHA.
    static func parseGitHead(_ contents: String) -> String? {
        guard let firstLine = contents.split(whereSeparator: \.isNewline).first else { return nil }
        let line = firstLine.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }

        if line.hasPrefix("ref:") {
            let ref = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
            guard !ref.isEmpty else { return nil }
            if ref.hasPrefix("refs/heads/") {
                let branch = String(ref.dropFirst("refs/heads/".count))
                return branch.isEmpty ? nil : branch
            }
            if ref.hasPrefix("refs/tags/") {
                let tag = String(ref.dropFirst("refs/tags/".count))
                return tag.isEmpty ? nil : tag
            }
            return ref
        }

        if (line.count == 40 || line.count == 64) && line.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
            return String(line.prefix(7))
        }
        return nil
    }

    // MARK: Private helpers

    private static func detectStackAndDevCommand(in folder: URL, root: URL) -> (ProjectStack?, String?) {
        // Check package.json before index.html because Vite/React projects have both.
        let packageJSON = folder.appending(component: "package.json")
        if hasRegularFile(at: packageJSON, in: root) {
            let devScript = readSmallFile(at: packageJSON, in: root, maxBytes: maxPackageJSONBytes)
                .flatMap(detectNodeDevScript(from:))
            let devCommand = devScript.map { "npm run \($0)" }
            return (.node(devScript: devScript), devCommand)
        }

        if hasRegularFile(at: folder.appending(component: "pyproject.toml"), in: root) ||
           hasRegularFile(at: folder.appending(component: "requirements.txt"), in: root) {
            let hasManagePy = hasRegularFile(at: folder.appending(component: "manage.py"), in: root)
            return (.python, hasManagePy ? "python3 manage.py runserver" : nil)
        }

        if hasRegularFile(at: folder.appending(component: "Cargo.toml"), in: root) {
            return (.rust, nil)
        }

        if hasRegularFile(at: folder.appending(component: "go.mod"), in: root) {
            return (.go, nil)
        }

        let publicIndex = folder
            .appending(component: "public", directoryHint: .isDirectory)
            .appending(component: "index.html")
        if hasRegularFile(at: publicIndex, in: root) {
            return (.staticSite, staticServerCommand(documentRoot: "public"))
        }

        if hasRegularFile(at: folder.appending(component: "index.html"), in: root) {
            return (.staticSite, staticServerCommand(documentRoot: "."))
        }

        return (nil, nil)
    }

    private static func splitShellSegments(_ command: String) -> [[String]] {
        var segments: [[String]] = []
        var currentSegment: [String] = []
        var currentToken = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaped = false

        func finishToken() {
            if !currentToken.isEmpty {
                currentSegment.append(currentToken)
                currentToken = ""
            }
        }

        func finishSegment() {
            finishToken()
            if !currentSegment.isEmpty {
                segments.append(currentSegment)
                currentSegment = []
            }
        }

        let chars = Array(command)
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if escaped {
                currentToken.append(ch)
                escaped = false
                index += 1
                continue
            }
            if inSingleQuote {
                if ch == "'" { inSingleQuote = false }
                else { currentToken.append(ch) }
                index += 1
                continue
            }
            if inDoubleQuote {
                if ch == "\\" { escaped = true }
                else if ch == "\"" { inDoubleQuote = false }
                else { currentToken.append(ch) }
                index += 1
                continue
            }

            switch ch {
            case "\\":
                escaped = true
            case "'":
                inSingleQuote = true
            case "\"":
                inDoubleQuote = true
            case ";", "\n", "\r":
                finishSegment()
            case "&", "|":
                finishSegment()
                if index + 1 < chars.count, chars[index + 1] == ch {
                    index += 1
                }
            case let c where c.isWhitespace:
                finishToken()
            default:
                currentToken.append(ch)
            }
            index += 1
        }
        finishSegment()
        return segments
    }

    private static func isDevServerSegment(_ tokens: [String]) -> Bool {
        var index = 0

        func skipEnvAssignments() {
            while index < tokens.count, isEnvAssignment(tokens[index]) {
                index += 1
            }
        }

        // Peel off environment assignments and common package-runner wrappers (cross-env, npx, pnpm exec, etc.).
        while index < tokens.count {
            skipEnvAssignments()
            guard index < tokens.count else { return false }
            let head = executableName(from: tokens[index])
            if head == "cross-env" || head == "env" {
                index += 1
                while index < tokens.count {
                    let arg = tokens[index]
                    if arg == "--" { index += 1; break }
                    if head == "env", arg == "-u" || arg == "--unset" {
                        index += 2
                        continue
                    }
                    if arg.hasPrefix("-") || isEnvAssignment(arg) {
                        index += 1
                        continue
                    }
                    break
                }
                continue
            }
            if head == "npx" || head == "pnpx" || head == "bunx" {
                index += 1
                while index < tokens.count {
                    let arg = tokens[index]
                    if arg == "--" { index += 1; break }
                    if arg == "-p" || arg == "--package" || arg == "-c" || arg == "--call" {
                        index += 2
                        continue
                    }
                    if arg.hasPrefix("-") {
                        index += 1
                        continue
                    }
                    break
                }
                continue
            }
            if head == "npm" || head == "pnpm" || head == "yarn" || head == "bun" {
                guard index + 1 < tokens.count else { return false }
                let sub = tokens[index + 1].lowercased()
                if sub == "exec" || sub == "dlx" || (head == "bun" && sub == "x") {
                    index += 2
                    while index < tokens.count {
                        let arg = tokens[index]
                        if arg == "--" { index += 1; break }
                        if arg.hasPrefix("-") { index += 1; continue }
                        break
                    }
                    continue
                }
                if (head == "yarn" || head == "pnpm"), !sub.hasPrefix("-") {
                    index += 1
                    continue
                }
                return false
            }
            break
        }

        guard index < tokens.count else { return false }
        let tool = executableName(from: tokens[index])
        let args = Array(tokens.dropFirst(index + 1))
        let lowerArgs = args.map { $0.lowercased() }

        if lowerArgs.contains("--help") || lowerArgs.contains("-h") ||
           lowerArgs.contains("--version") || lowerArgs.contains("-v") {
            return false
        }

        let firstSubcommand = lowerArgs.first { !$0.hasPrefix("-") }

        if alwaysDevServerTools.contains(tool) {
            return true
        }
        if tool == "vite" {
            guard let sub = firstSubcommand else { return true }
            return sub != "build" && sub != "optimize"
        }
        if tool == "parcel" {
            guard let sub = firstSubcommand else { return true }
            return sub != "build" && sub != "watch"
        }
        if tool == "nuxt" {
            guard let sub = firstSubcommand else { return true }
            return sub == "dev" || sub == "preview"
        }
        if let allowed = devServerSubcommands[tool] {
            guard let sub = firstSubcommand else { return false }
            return allowed.contains(sub)
        }
        if tool == "esbuild" {
            return lowerArgs.contains { $0 == "--serve" || $0.hasPrefix("--serve=") || $0 == "--servedir" || $0.hasPrefix("--servedir=") }
        }
        if tool == "eleventy" || tool == "@11ty/eleventy" {
            return lowerArgs.contains("--serve")
        }
        return false
    }

    private static func executableName(from token: String) -> String {
        let lower = token.lowercased()
        if lower.hasPrefix("@") { return lower }
        if let slash = lower.lastIndex(of: "/") {
            return String(lower[lower.index(after: slash)...])
        }
        return lower
    }

    private static func isEnvAssignment(_ token: String) -> Bool {
        guard let eq = token.firstIndex(of: "="), eq > token.startIndex else { return false }
        let name = token[..<eq]
        guard let first = name.first, first == "_" || (first.isASCII && first.isLetter) else { return false }
        return name.allSatisfy { $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
    }

    private static func detectGitBranch(in folder: URL, root: URL) -> String? {
        let headURL = folder
            .appending(component: ".git", directoryHint: .isDirectory)
            .appending(component: "HEAD")
        guard let data = readSmallFile(at: headURL, in: root, maxBytes: maxGitHeadBytes),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return parseGitHead(text)
    }

    private static func hasRegularFile(at url: URL, in root: URL) -> Bool {
        guard let contained = try? ContainedFile(url, in: root),
              let parentFD = try? contained.openParentDirectory() else { return false }
        defer { close(parentFD) }
        guard let fd = try? contained.openRegularFile(in: parentFD) else { return false }
        close(fd)
        return true
    }

    private static func readSmallFile(at url: URL, in root: URL, maxBytes: Int) -> Data? {
        guard let contained = try? ContainedFile(url, in: root),
              let parentFD = try? contained.openParentDirectory() else { return nil }
        defer { close(parentFD) }
        guard let fd = try? contained.openRegularFile(in: parentFD) else { return nil }
        defer { close(fd) }
        guard let info = try? ContainedFile.status(of: fd), info.st_size <= maxBytes else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        do {
            let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
            return data.count <= maxBytes ? data : nil
        } catch {
            return nil
        }
    }
}
