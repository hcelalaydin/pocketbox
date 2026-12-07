import XCTest
@testable import Pocketbox

final class AppShellTests: XCTestCase {
    func testLocalWebHosts() throws {
        let local = [
            "http://0.0.0.0:8000", "http://127.23.45.67", "http://127.1", "http://0x7f000001",
            "http://LOCALHOST.", "https://app.localhost.", "http://localhost%2E",
            "http://printer.local.", "http://10.1.2.3", "http://172.31.2.3", "http://192.168.2.3",
            "http://169.254.2.3", "http://[::]:8000", "http://[::1]", "http://[0:0:0:0:0:0:0:1]",
            "http://[fe80::1%25en0]", "http://[febf::1]", "http://[fc00::1]", "http://[fd12::1]",
            "http://[::ffff:127.0.0.1]", "http://[::ffff:7f00:1]", "http://[::ffff:192.168.1.2]",
        ]
        for rawURL in local {
            let url = try XCTUnwrap(URL(string: rawURL))
            XCTAssertTrue(AppModel.isLocal(url), rawURL)
        }
    }

    func testExternalWebHosts() throws {
        let external = [
            "https://localhost.example.com", "https://mylocalhost", "https://10.1.2.3.example.com",
            "http://169.253.2.3", "http://172.32.2.3", "http://[fe7f::1]", "http://[fec0::1]",
            "https://[2001:db8::1]", "http://[::ffff:8.8.8.8]",
        ]
        for rawURL in external {
            let url = try XCTUnwrap(URL(string: rawURL))
            XCTAssertFalse(AppModel.isLocal(url), rawURL)
            XCTAssertNotNil(AppModel.linkHost(url), rawURL)
        }
    }

    func testEmptyWebHostsAreRejected() throws {
        for rawURL in ["http://", "https:///path"] {
            let url = try XCTUnwrap(URL(string: rawURL))
            XCTAssertNil(AppModel.linkHost(url), rawURL)
            XCTAssertFalse(AppModel.isLocal(url), rawURL)
        }
    }

    @MainActor
    func testSplitFillsTheEmptyPrimaryPane() {
        let scene = SceneState()
        let id = UUID()
        scene.isWide = true

        scene.showInSplit(id)
        scene.showInSplit(id)

        XCTAssertEqual(scene.selectedID, id)
        XCTAssertNil(scene.splitID)
        XCTAssertEqual(scene.focusedPane, .primary)
    }

    @MainActor
    func testSplitKeepsTwoDistinctSessions() {
        let scene = SceneState()
        let primary = UUID()
        let secondary = UUID()
        scene.isWide = true
        scene.selectedID = primary

        scene.showInSplit(secondary)
        scene.showInSplit(primary)

        XCTAssertEqual(scene.selectedID, primary)
        XCTAssertEqual(scene.splitID, secondary)
        XCTAssertEqual(scene.focusedSessionID, secondary)
    }

    @MainActor
    func testShowingTheOtherSessionSwapsSplitPanes() {
        let scene = SceneState()
        let first = UUID()
        let second = UUID()
        scene.isWide = true
        scene.selectedID = first
        scene.splitID = second
        scene.focusedPane = .secondary

        scene.show(first)

        XCTAssertEqual(scene.selectedID, second)
        XCTAssertEqual(scene.splitID, first)
        XCTAssertEqual(scene.focusedSessionID, first)
    }

    @MainActor
    func testFirstRunCanFinishWithoutSessionAfterBootFailure() {
        let completion = AppModel.OnboardingCompletion(phase: .failed("Boot failed"), isReplay: false)

        XCTAssertEqual(completion, .finishWithoutSession)
    }

    @MainActor
    func testFirstRunWaitsForLinuxUntilItCanStartASession() {
        let startingPhases: [LinuxEnvironment.Phase] = [
            .idle, .unpacking(progress: 0.5, message: "Preparing Linux"), .booting,
        ]
        for phase in startingPhases {
            XCTAssertEqual(AppModel.OnboardingCompletion(phase: phase, isReplay: false), .waitForLinux)
        }
        XCTAssertEqual(AppModel.OnboardingCompletion(phase: .running, isReplay: false), .finishWithSession)
    }

    @MainActor
    func testReplayedWelcomeFinishesWithoutSessionRegardlessOfBoot() {
        for phase in [LinuxEnvironment.Phase.booting, .failed("Boot failed"), .running] {
            XCTAssertEqual(AppModel.OnboardingCompletion(phase: phase, isReplay: true), .finishWithoutSession)
        }
    }
}
final class AppShellRecipeTests: XCTestCase {
    func testCRLFRecipeKeepsMetadataAndNormalizesScript() {
        let script = "#!/bin/sh\r\n# name: Setup\r\n# network: yes\r\n# order: 7\r\n# ---\r\n# name: Ignored\r\nset -e\r\n"
        let recipe = Recipe.parse(id: "setup", script: script)

        XCTAssertEqual(recipe.name, "Setup")
        XCTAssertTrue(recipe.needsNetwork)
        XCTAssertEqual(recipe.order, 7)
        XCTAssertEqual(recipe.script, script.replacingOccurrences(of: "\r\n", with: "\n"))
    }

    func testTemplateQuotesTheRecipeNameAndKeepsItOnOneLine() {
        let name = #"My "Test" $App's `echo hi`"#
        let script = Recipe.template(name: name)

        XCTAssertEqual(Recipe.parse(id: "test", script: script).name, name)
        XCTAssertTrue(script.contains(#"pb_done 'My "Test" $App'\''s `echo hi` is ready'"#))
        let multiline = Recipe.template(name: "First\r\nSecond\nThird")
        XCTAssertEqual(Recipe.parse(id: "test", script: multiline).name, "First Second Third")
    }
}
