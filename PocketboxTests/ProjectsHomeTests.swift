import Foundation
import XCTest
@testable import Pocketbox

final class ProjectsHomeTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @discardableResult
    private func makeProject(_ name: String, in root: URL, files: [String: String] = [:]) throws -> URL {
        let folder = root.appending(component: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (relativePath, content) in files {
            let destination = folder.appending(path: relativePath)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(content.utf8).write(to: destination)
        }
        return folder
    }

    func testDetectsNodeStackAndDevScriptPriority() throws {
        let root = try temporaryRoot()
        let vite = try makeProject("vite-app", in: root, files: [
            "package.json": #"{"name":"vite-app","scripts":{"start":"node server.js","dev":"vite"}}"#,
            "index.html": "<!doctype html>",
        ])
        let worker = try makeProject("worker", in: root, files: [
            "package.json": #"{"scripts":{"build":"tsc","start":"node dist/worker.js"}}"#,
        ])
        let cra = try makeProject("cra-app", in: root, files: [
            "package.json": #"{"scripts":{"build":"react-scripts build","start":"react-scripts start"}}"#,
        ])
        let vue = try makeProject("docs", in: root, files: [
            "package.json": #"{"scripts":{"dev":"tsc --watch","serve":"vue-cli-service serve"}}"#,
        ])
        let lib = try makeProject("utils", in: root, files: [
            "package.json": #"{"scripts":{"test":"vitest","dev":"   "}}"#,
        ])
        let broken = try makeProject("broken-json", in: root, files: [
            "package.json": "{not valid json",
        ])

        let viteProject = ProjectDetector.inspect(folder: vite, in: root, guestPath: "/root/projects/vite-app")
        XCTAssertEqual(viteProject.stack, .node(devScript: "dev"))
        XCTAssertEqual(viteProject.stack?.badgeText, "Node · dev")
        XCTAssertEqual(viteProject.devCommand, "npm run dev")

        let workerProject = ProjectDetector.inspect(folder: worker, in: root, guestPath: "/root/projects/worker")
        XCTAssertEqual(workerProject.stack, .node(devScript: nil))
        XCTAssertEqual(workerProject.stack?.badgeText, "Node")
        XCTAssertNil(workerProject.devCommand)

        let craProject = ProjectDetector.inspect(folder: cra, in: root, guestPath: "/root/projects/cra-app")
        XCTAssertEqual(craProject.stack, .node(devScript: "start"))
        XCTAssertEqual(craProject.stack?.badgeText, "Node · start")
        XCTAssertEqual(craProject.devCommand, "npm run start")

        let vueProject = ProjectDetector.inspect(folder: vue, in: root, guestPath: "/root/projects/docs")
        XCTAssertEqual(vueProject.stack, .node(devScript: "serve"))
        XCTAssertEqual(vueProject.devCommand, "npm run serve")

        let libProject = ProjectDetector.inspect(folder: lib, in: root, guestPath: "/root/projects/utils")
        XCTAssertEqual(libProject.stack, .node(devScript: nil))
        XCTAssertEqual(libProject.stack?.badgeText, "Node")
        XCTAssertNil(libProject.devCommand)

        let brokenProject = ProjectDetector.inspect(folder: broken, in: root, guestPath: "/root/projects/broken-json")
        XCTAssertEqual(brokenProject.stack, .node(devScript: nil))
        XCTAssertNil(brokenProject.devCommand)
    }

    func testIsDevServerScriptMatchesServersAndRejectsWorkersOrBuilds() {
        let accepted = [
            "vite",
            "vite --port 5173",
            "vite dev",
            "vite preview",
            "./node_modules/.bin/vite --host 127.0.0.1",
            "next dev",
            "NODE_ENV=development next dev -p 3000",
            "prisma generate && next dev",
            "webpack serve",
            "webpack serve --mode development",
            "webpack-dev-server",
            "react-scripts start",
            "cross-env PORT=3000 react-scripts start",
            "astro dev",
            "nuxt dev",
            "nuxi dev",
            "parcel",
            "parcel src/index.html",
            "parcel serve index.html",
            "http-server",
            "npx --yes http-server ./dist -p 8080",
            "serve",
            "serve -s build",
            "live-server",
            "vue-cli-service serve",
            "ng serve",
            "esbuild src/index.ts --servedir=public",
            "eleventy --serve",
        ]
        for script in accepted {
            XCTAssertTrue(ProjectDetector.isDevServerScript(script), "Expected dev server match for: \(script)")
        }

        let rejected = [
            "",
            "   ",
            "node worker.js",
            "node dist/index.js",
            "node server.js",
            "tsx src/worker.ts",
            "tsc --watch",
            "vitest",
            "vite build",
            "next build",
            "next start",
            "astro build",
            "nuxt build",
            "parcel build src/index.html",
            "parcel watch src/index.html",
            "webpack --mode production",
            "react-scripts build",
            "echo vite",
            #"node -e "console.log('vite')""#,
            "vite --help",
        ]
        for script in rejected {
            XCTAssertFalse(ProjectDetector.isDevServerScript(script), "Expected rejection for: \(script)")
        }
    }

    func testDetectsPythonRustGoStaticAndPlainFolders() throws {
        let root = try temporaryRoot()
        let pyproject = try makeProject("py-pkg", in: root, files: ["pyproject.toml": "[project]\nname='pkg'\n"])
        let django = try makeProject("django-app", in: root, files: [
            "requirements.txt": "django\n",
            "manage.py": "#!/usr/bin/env python3\n",
        ])
        let rust = try makeProject("rust-cli", in: root, files: ["Cargo.toml": "[package]\nname='cli'\n"])
        let go = try makeProject("go-svc", in: root, files: ["go.mod": "module example.com/svc\n"])
        let site = try makeProject("my-site", in: root, files: ["index.html": "<h1>Hi</h1>"])
        let publicSite = try makeProject("pub-site", in: root, files: ["public/index.html": "<h1>Public</h1>"])
        let plain = try makeProject("notes", in: root)

        let pyResult = ProjectDetector.inspect(folder: pyproject, in: root, guestPath: "/root/projects/py-pkg")
        XCTAssertEqual(pyResult.stack, .python)
        XCTAssertEqual(pyResult.stack?.badgeText, "Python")
        XCTAssertNil(pyResult.devCommand)

        let djangoResult = ProjectDetector.inspect(folder: django, in: root, guestPath: "/root/projects/django-app")
        XCTAssertEqual(djangoResult.stack, .python)
        XCTAssertEqual(djangoResult.devCommand, "python3 manage.py runserver")

        let rustResult = ProjectDetector.inspect(folder: rust, in: root, guestPath: "/root/projects/rust-cli")
        XCTAssertEqual(rustResult.stack, .rust)
        XCTAssertEqual(rustResult.stack?.badgeText, "Rust")
        XCTAssertNil(rustResult.devCommand)

        let goResult = ProjectDetector.inspect(folder: go, in: root, guestPath: "/root/projects/go-svc")
        XCTAssertEqual(goResult.stack, .go)
        XCTAssertEqual(goResult.stack?.badgeText, "Go")
        XCTAssertNil(goResult.devCommand)

        let siteResult = ProjectDetector.inspect(folder: site, in: root, guestPath: "/root/projects/my-site")
        XCTAssertEqual(siteResult.stack, .staticSite)
        XCTAssertEqual(siteResult.stack?.badgeText, "Static")
        XCTAssertEqual(siteResult.devCommand, ProjectDetector.staticServerCommand(documentRoot: "."))

        let publicSiteResult = ProjectDetector.inspect(folder: publicSite, in: root, guestPath: "/root/projects/pub-site")
        XCTAssertEqual(publicSiteResult.stack, .staticSite)
        XCTAssertEqual(publicSiteResult.devCommand, ProjectDetector.staticServerCommand(documentRoot: "public"))

        let plainResult = ProjectDetector.inspect(folder: plain, in: root, guestPath: "/root/projects/notes")
        XCTAssertNil(plainResult.stack)
        XCTAssertNil(plainResult.devCommand)
        XCTAssertNil(plainResult.gitBranch)
    }

    func testStaticServerCommandIsLoopbackOnlyPrefersHttpdAndShowsGuidance() {
        let command = ProjectDetector.staticServerCommand(documentRoot: ".")
        XCTAssertTrue(command.contains("command -v httpd"))
        XCTAssertTrue(command.contains("httpd -f -v -p 127.0.0.1:8080"))
        XCTAssertTrue(command.contains("(\"127.0.0.1\", 8080)"))
        XCTAssertFalse(command.contains("0.0.0.0"))
        XCTAssertFalse(command.contains("python3 -m http.server"))
        XCTAssertTrue(command.contains("-name '.*'"))
        XCTAssertTrue(command.contains("apk add busybox-extras"))
        XCTAssertTrue(command.contains("Static website"))
    }

    func testParsesGitHeadBranchesTagsAndDetachedCommits() {
        XCTAssertEqual(ProjectDetector.parseGitHead("ref: refs/heads/main\n"), "main")
        XCTAssertEqual(ProjectDetector.parseGitHead("ref: refs/heads/feature/projects-home\r\n"), "feature/projects-home")
        XCTAssertEqual(ProjectDetector.parseGitHead("ref:   refs/heads/develop  \n"), "develop")
        XCTAssertEqual(ProjectDetector.parseGitHead("ref: refs/tags/v1.2.3\n"), "v1.2.3")
        XCTAssertEqual(
            ProjectDetector.parseGitHead("e3b0c44298fc1c149afbf4c8996fb92427ae41e4\n"),
            "e3b0c44"
        )
        XCTAssertEqual(
            ProjectDetector.parseGitHead("a1b2c3d4e5f60718293a4b5c6d7e8f901234567890abcdef1234567890abcdef\n"),
            "a1b2c3d"
        )
        XCTAssertNil(ProjectDetector.parseGitHead(""))
        XCTAssertNil(ProjectDetector.parseGitHead("   \n"))
        XCTAssertNil(ProjectDetector.parseGitHead("ref: refs/heads/\n"))
        XCTAssertNil(ProjectDetector.parseGitHead("not a valid head"))
    }

    func testScanReadsGitHeadSortsByModifiedAndBuildsGuestPaths() throws {
        let root = try temporaryRoot()
        let older = try makeProject("alpha", in: root, files: [
            "go.mod": "module alpha\n",
            ".git/HEAD": "ref: refs/heads/main\n",
        ])
        let newer = try makeProject("beta app", in: root, files: [
            "index.html": "<p>hello</p>",
            ".git/HEAD": "ref: refs/heads/feat/ui\n",
        ])

        let olderDate = Date(timeIntervalSince1970: 1_700_000_000)
        let newerDate = Date(timeIntervalSince1970: 1_700_001_000)
        try FileManager.default.setAttributes([.modificationDate: olderDate], ofItemAtPath: older.path)
        try FileManager.default.setAttributes([.modificationDate: newerDate], ofItemAtPath: newer.path)

        let scanned = ProjectDetector.scan(in: root)
        XCTAssertEqual(scanned.map(\.name), ["beta app", "alpha"])
        XCTAssertEqual(scanned[0].guestPath, "/root/projects/beta app")
        XCTAssertEqual(scanned[0].gitBranch, "feat/ui")
        XCTAssertEqual(scanned[0].stack, .staticSite)
        XCTAssertEqual(scanned[0].devCommand, ProjectDetector.staticServerCommand(documentRoot: "."))

        XCTAssertEqual(scanned[1].guestPath, "/root/projects/alpha")
        XCTAssertEqual(scanned[1].gitBranch, "main")
        XCTAssertEqual(scanned[1].stack, .go)
        XCTAssertNil(scanned[1].devCommand)
    }

    func testScanSkipsHiddenFoldersLooseFilesAndEscapingSymlinks() throws {
        let root = try temporaryRoot()
        let outside = try temporaryRoot()
        try Data(#"{"scripts":{"dev":"evil"}}"#.utf8).write(to: outside.appending(component: "package.json"))
        try Data("ref: refs/heads/secret\n".utf8).write(to: outside.appending(component: "HEAD"))

        try makeProject(".attachments", in: root, files: ["index.html": "ignored"])
        try Data("loose file".utf8).write(to: root.appending(component: "README.md"))
        try FileManager.default.createSymbolicLink(
            at: root.appending(component: "linked-outside"),
            withDestinationURL: outside
        )

        let sneaky = try makeProject("sneaky", in: root)
        try FileManager.default.createSymbolicLink(
            at: sneaky.appending(component: "package.json"),
            withDestinationURL: outside.appending(component: "package.json")
        )
        let gitDir = sneaky.appending(component: ".git", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(
            at: gitDir.appending(component: "HEAD"),
            withDestinationURL: outside.appending(component: "HEAD")
        )

        let scanned = ProjectDetector.scan(in: root)
        XCTAssertEqual(scanned.map(\.name), ["sneaky"])
        XCTAssertNil(scanned[0].stack)
        XCTAssertNil(scanned[0].devCommand)
        XCTAssertNil(scanned[0].gitBranch)
    }

    func testDirectoryNamedPackageJSONIsIgnored() throws {
        let root = try temporaryRoot()
        let folder = try makeProject("weird", in: root)
        try FileManager.default.createDirectory(
            at: folder.appending(component: "package.json", directoryHint: .isDirectory),
            withIntermediateDirectories: false
        )

        let project = ProjectDetector.inspect(folder: folder, in: root, guestPath: "/root/projects/weird")
        XCTAssertNil(project.stack)
        XCTAssertNil(project.devCommand)
    }

    func testEmptyAndMissingRootReturnEmptyList() throws {
        let root = try temporaryRoot()
        XCTAssertTrue(ProjectDetector.scan(in: root).isEmpty)

        let missing = root.appending(component: "does-not-exist", directoryHint: .isDirectory)
        XCTAssertTrue(ProjectDetector.scan(in: missing).isEmpty)
    }

    func testFilterMatchesNameStackAndBranch() {
        let projects = [
            DetectedProject(
                url: URL(fileURLWithPath: "/tmp/web"),
                name: "web",
                guestPath: "/root/projects/web",
                stack: .node(devScript: "dev"),
                devCommand: "npm run dev",
                gitBranch: "main",
                modified: nil
            ),
            DetectedProject(
                url: URL(fileURLWithPath: "/tmp/ml"),
                name: "ml",
                guestPath: "/root/projects/ml",
                stack: .python,
                devCommand: nil,
                gitBranch: "experiment/bert",
                modified: nil
            ),
        ]

        XCTAssertEqual(ProjectDetector.filter(projects, query: "").count, 2)
        XCTAssertEqual(ProjectDetector.filter(projects, query: "   ").count, 2)
        XCTAssertEqual(ProjectDetector.filter(projects, query: "WEB").map(\.name), ["web"])
        XCTAssertEqual(ProjectDetector.filter(projects, query: "python").map(\.name), ["ml"])
        XCTAssertEqual(ProjectDetector.filter(projects, query: "bert").map(\.name), ["ml"])
        XCTAssertTrue(ProjectDetector.filter(projects, query: "rust").isEmpty)
    }

    func testScanIncludesHiddenUserReposWhenEnabledButAlwaysSkipsInternalFolders() throws {
        let root = try temporaryRoot()
        try makeProject("app", in: root, files: ["go.mod": "module app\n"])
        try makeProject(".dotfiles", in: root, files: [
            "package.json": #"{"scripts":{"dev":"vite"}}"#,
            ".git/HEAD": "ref: refs/heads/main\n",
        ])
        try makeProject(".attachments", in: root, files: ["index.html": "ignored"])
        try makeProject(".Trash", in: root, files: ["index.html": "ignored"])

        let visibleOnly = ProjectDetector.scan(in: root, includeHidden: false)
        XCTAssertEqual(visibleOnly.map(\.name), ["app"])

        let withHidden = ProjectDetector.scan(in: root, includeHidden: true)
        XCTAssertEqual(Set(withHidden.map(\.name)), Set(["app", ".dotfiles"]))
        let dotfiles = try XCTUnwrap(withHidden.first { $0.name == ".dotfiles" })
        XCTAssertEqual(dotfiles.stack, .node(devScript: "dev"))
        XCTAssertEqual(dotfiles.devCommand, "npm run dev")
        XCTAssertEqual(dotfiles.gitBranch, "main")
        XCTAssertEqual(dotfiles.guestPath, "/root/projects/.dotfiles")
    }

    func testSectionVisibilityAvoidsContradictoryNoResultsDuringSearch() {
        let idle = ProjectDetector.sectionVisibility(isProjectsRoot: true, query: "", projectCount: 0, entryCount: 0)
        XCTAssertTrue(idle.showProjects)
        XCTAssertTrue(idle.showFiles)
        XCTAssertFalse(idle.showNoResults)

        let projectOnlyMatch = ProjectDetector.sectionVisibility(
            isProjectsRoot: true, query: "Python", projectCount: 1, entryCount: 0
        )
        XCTAssertTrue(projectOnlyMatch.showProjects)
        XCTAssertFalse(projectOnlyMatch.showFiles)
        XCTAssertFalse(projectOnlyMatch.showNoResults)

        let fileOnlyMatch = ProjectDetector.sectionVisibility(
            isProjectsRoot: true, query: "README", projectCount: 0, entryCount: 1
        )
        XCTAssertFalse(fileOnlyMatch.showProjects)
        XCTAssertTrue(fileOnlyMatch.showFiles)
        XCTAssertFalse(fileOnlyMatch.showNoResults)

        let bothMatch = ProjectDetector.sectionVisibility(
            isProjectsRoot: true, query: "web", projectCount: 1, entryCount: 1
        )
        XCTAssertTrue(bothMatch.showProjects)
        XCTAssertTrue(bothMatch.showFiles)
        XCTAssertFalse(bothMatch.showNoResults)

        let noMatch = ProjectDetector.sectionVisibility(
            isProjectsRoot: true, query: "missing", projectCount: 0, entryCount: 0
        )
        XCTAssertFalse(noMatch.showProjects)
        XCTAssertTrue(noMatch.showFiles)
        XCTAssertTrue(noMatch.showNoResults)

        let subfolderNoMatch = ProjectDetector.sectionVisibility(
            isProjectsRoot: false, query: "missing", projectCount: 0, entryCount: 0
        )
        XCTAssertFalse(subfolderNoMatch.showProjects)
        XCTAssertTrue(subfolderNoMatch.showFiles)
        XCTAssertTrue(subfolderNoMatch.showNoResults)
    }
}
