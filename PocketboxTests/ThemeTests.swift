import SwiftTerm
import SwiftUI
import UIKit
import XCTest
@testable import Pocketbox

final class ThemeTests: XCTestCase {

    // MARK: - Accent contrast (U1 #1)

    func testContrastRatioFormulaMatchesWCAGReferenceValues() {
        XCTAssertEqual(AccentPalette.contrastRatio(between: 0xFFFFFF, and: 0x000000), 21.0, accuracy: 0.01)
        XCTAssertEqual(AccentPalette.contrastRatio(between: 0x0E7A3E, and: 0x0E7A3E), 1.0, accuracy: 0.001)
        // Symmetry check.
        XCTAssertEqual(
            AccentPalette.contrastRatio(between: AccentPalette.lightAccent, and: 0xFFFFFF),
            AccentPalette.contrastRatio(between: 0xFFFFFF, and: AccentPalette.lightAccent),
            accuracy: 0.0001
        )
        // The previous single mint accent (#34D375) failed WCAG AA on white (~1.96:1).
        XCTAssertLessThan(AccentPalette.contrastRatio(between: AccentPalette.darkAccent, and: 0xFFFFFF), 2.0)
    }

    func testLightAccentMeetsWCAGAAOnWhiteAndGroupedBackground() {
        let onWhite = AccentPalette.contrastRatio(between: AccentPalette.lightAccent, and: 0xFFFFFF)
        let onLightGrouped = AccentPalette.contrastRatio(between: AccentPalette.lightAccent, and: 0xF2F2F7)

        XCTAssertGreaterThanOrEqual(onWhite, 4.5, "Light accent must reach >= 4.5:1 on white (got \(onWhite))")
        XCTAssertGreaterThanOrEqual(onLightGrouped, 4.5, "Light accent must reach >= 4.5:1 on light grouped background (got \(onLightGrouped))")
    }

    func testDarkAccentMeetsWCAGAAOnDarkSurfaces() {
        let onBlack = AccentPalette.contrastRatio(between: AccentPalette.darkAccent, and: 0x000000)
        let onDarkCard = AccentPalette.contrastRatio(between: AccentPalette.darkAccent, and: 0x1C1C1E)

        XCTAssertGreaterThanOrEqual(onBlack, 4.5, "Dark accent must reach >= 4.5:1 on black (got \(onBlack))")
        XCTAssertGreaterThanOrEqual(onDarkCard, 4.5, "Dark accent must reach >= 4.5:1 on dark card surface (got \(onDarkCard))")
    }

    func testAccentForegroundTextMeetsWCAGAAInBothModes() {
        let lightFillContrast = AccentPalette.contrastRatio(
            between: AccentPalette.lightForeground,
            and: AccentPalette.lightAccent
        )
        let darkFillContrast = AccentPalette.contrastRatio(
            between: AccentPalette.darkForeground,
            and: AccentPalette.darkAccent
        )

        XCTAssertGreaterThanOrEqual(lightFillContrast, 4.5, "Light accent button text contrast too low (\(lightFillContrast))")
        XCTAssertGreaterThanOrEqual(darkFillContrast, 4.5, "Dark accent button text contrast too low (\(darkFillContrast))")
    }

    @MainActor
    func testAccentColorAssetCatalogVariantsMeetWCAGAA() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: AppModel.self), compatibleWith: nil))
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)

        let lightAccent = try XCTUnwrap(rgbComponents(of: accent.resolvedColor(with: lightTraits)))
        let darkAccent = try XCTUnwrap(rgbComponents(of: accent.resolvedColor(with: darkTraits)))
        let lightInk = try XCTUnwrap(rgbComponents(of: AccentPalette.foregroundUI.resolvedColor(with: lightTraits)))
        let darkInk = try XCTUnwrap(rgbComponents(of: AccentPalette.foregroundUI.resolvedColor(with: darkTraits)))

        let white = (red: 1.0, green: 1.0, blue: 1.0)
        let black = (red: 0.0, green: 0.0, blue: 0.0)

        XCTAssertGreaterThanOrEqual(AccentPalette.contrastRatio(between: lightAccent, and: white), 4.5)
        XCTAssertGreaterThanOrEqual(AccentPalette.contrastRatio(between: darkAccent, and: black), 4.5)
        XCTAssertGreaterThanOrEqual(AccentPalette.contrastRatio(between: lightInk, and: lightAccent), 4.5)
        XCTAssertGreaterThanOrEqual(AccentPalette.contrastRatio(between: darkInk, and: darkAccent), 4.5)
    }

    // MARK: - Automatic terminal theme (U1 #15)

    @MainActor
    func testAutomaticThemeIsListedFirstAndKeepsExistingThemes() {
        let all = TerminalTheme.all

        XCTAssertEqual(all.first?.id, TerminalTheme.automaticID)
        XCTAssertEqual(all.first?.name, "Automatic")
        let expectedFixedIDs = ["midnight", "paper", "harbor", "ember", "forest", "contrast"]
        XCTAssertEqual(Array(all.dropFirst()).map(\.id), expectedFixedIDs)
    }

    @MainActor
    func testAutomaticThemeResolvesPaperInLightAndMidnightInDark() {
        let light = TerminalTheme.named(TerminalTheme.automaticID, systemIsDark: false)
        let dark = TerminalTheme.named(TerminalTheme.automaticID, systemIsDark: true)

        XCTAssertEqual(light.id, TerminalTheme.automaticID)
        XCTAssertEqual(light.name, "Automatic")
        XCTAssertFalse(light.isDark)
        XCTAssertEqual(light.background, TerminalTheme.paper.background)
        XCTAssertEqual(light.foreground, TerminalTheme.paper.foreground)
        XCTAssertEqual(light.cursor, TerminalTheme.paper.cursor)
        XCTAssertEqual(light.selection, TerminalTheme.paper.selection)
        XCTAssertEqual(light.ansi, TerminalTheme.paper.ansi)

        XCTAssertEqual(dark.id, TerminalTheme.automaticID)
        XCTAssertEqual(dark.name, "Automatic")
        XCTAssertTrue(dark.isDark)
        XCTAssertEqual(dark.background, TerminalTheme.midnight.background)
        XCTAssertEqual(dark.foreground, TerminalTheme.midnight.foreground)
        XCTAssertEqual(dark.cursor, TerminalTheme.midnight.cursor)
        XCTAssertEqual(dark.selection, TerminalTheme.midnight.selection)
        XCTAssertEqual(dark.ansi, TerminalTheme.midnight.ansi)
    }

    @MainActor
    func testFixedThemesIgnoreSystemAppearanceAndUnknownFallsBackToMidnight() {
        let harborLight = TerminalTheme.named("harbor", systemIsDark: false)
        let harborDark = TerminalTheme.named("harbor", systemIsDark: true)
        XCTAssertEqual(harborLight, TerminalTheme.harbor)
        XCTAssertEqual(harborDark, TerminalTheme.harbor)

        XCTAssertEqual(TerminalTheme.named("nonexistent", systemIsDark: false), TerminalTheme.midnight)
    }

    @MainActor
    func testNewInstallDefaultsToAutomaticAndPersistsAcrossOnboarding() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstLaunch = AppearanceSettings(defaults: defaults, systemIsDark: false)
        XCTAssertEqual(firstLaunch.themeID, TerminalTheme.automaticID)
        XCTAssertTrue(firstLaunch.isAutomaticTheme)
        XCTAssertEqual(firstLaunch.theme.background, TerminalTheme.paper.background)
        XCTAssertEqual(defaults.string(forKey: AppearanceSettings.themeKey), TerminalTheme.automaticID)

        // Completing onboarding must not revert a new install to Midnight on next launch.
        defaults.set(true, forKey: "onboarding.done")
        let secondLaunch = AppearanceSettings(defaults: defaults, systemIsDark: true)
        XCTAssertEqual(secondLaunch.themeID, TerminalTheme.automaticID)
        XCTAssertEqual(secondLaunch.theme.background, TerminalTheme.midnight.background)
    }

    @MainActor
    func testExistingInstallWithoutSavedThemeKeepsMidnight() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "onboarding.done")

        let upgraded = AppearanceSettings(defaults: defaults, systemIsDark: false)
        XCTAssertEqual(upgraded.themeID, TerminalTheme.midnight.id)
        XCTAssertFalse(upgraded.isAutomaticTheme)
        XCTAssertEqual(upgraded.theme, TerminalTheme.midnight)
    }

    @MainActor
    func testExistingInstallUpgradingDuringWelcomeReplayKeepsMidnight() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: "onboarding.done")

        let upgraded = AppearanceSettings(defaults: defaults, systemIsDark: false)
        XCTAssertEqual(upgraded.themeID, TerminalTheme.midnight.id)
        XCTAssertFalse(upgraded.isAutomaticTheme)
        XCTAssertEqual(upgraded.theme, TerminalTheme.midnight)
    }

    @MainActor
    func testEmptyStoredThemeFallsBackToAutomaticOnFreshInstallAndMidnightOnUpgrade() throws {
        let (freshDefaults, freshSuite) = try makeDefaults()
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        freshDefaults.set("", forKey: AppearanceSettings.themeKey)

        let fresh = AppearanceSettings(defaults: freshDefaults, systemIsDark: false)
        XCTAssertEqual(fresh.themeID, TerminalTheme.automaticID)
        XCTAssertEqual(fresh.theme.background, TerminalTheme.paper.background)

        let (upgradeDefaults, upgradeSuite) = try makeDefaults()
        defer { upgradeDefaults.removePersistentDomain(forName: upgradeSuite) }
        upgradeDefaults.set(true, forKey: "onboarding.done")
        upgradeDefaults.set("", forKey: AppearanceSettings.themeKey)

        let upgraded = AppearanceSettings(defaults: upgradeDefaults, systemIsDark: false)
        XCTAssertEqual(upgraded.themeID, TerminalTheme.midnight.id)
    }

    @MainActor
    func testThemePickerResolvesAutomaticPaletteAndSwatchesForSystemAppearance() throws {
        let lightThemes = ThemePicker.themes(for: .light)
        let darkThemes = ThemePicker.themes(for: .dark)
        let lightAutomatic = try XCTUnwrap(lightThemes.first)
        let darkAutomatic = try XCTUnwrap(darkThemes.first)

        XCTAssertEqual(lightAutomatic.id, TerminalTheme.automaticID)
        XCTAssertEqual(lightAutomatic.background, TerminalTheme.paper.background)
        XCTAssertEqual(lightAutomatic.foreground, TerminalTheme.paper.foreground)
        XCTAssertEqual(lightAutomatic.ansi, TerminalTheme.paper.ansi)
        XCTAssertEqual(darkAutomatic.id, TerminalTheme.automaticID)
        XCTAssertEqual(darkAutomatic.background, TerminalTheme.midnight.background)
        XCTAssertEqual(darkAutomatic.foreground, TerminalTheme.midnight.foreground)
        XCTAssertEqual(darkAutomatic.ansi, TerminalTheme.midnight.ansi)
        XCTAssertEqual(lightThemes.dropFirst(), darkThemes.dropFirst())

        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let swatch = UIColor(lightAutomatic.ansiColor(at: 2))
        let resolvedLight = try XCTUnwrap(rgbComponents(of: swatch.resolvedColor(with: lightTraits)))
        let expectedLight = try XCTUnwrap(rgbComponents(of: TerminalTheme.uiColor(TerminalTheme.paper.ansi[2])))
        let resolvedDark = try XCTUnwrap(rgbComponents(of: swatch.resolvedColor(with: darkTraits)))
        let expectedDark = try XCTUnwrap(rgbComponents(of: TerminalTheme.uiColor(TerminalTheme.midnight.ansi[2])))
        XCTAssertEqual(resolvedLight.red, expectedLight.red, accuracy: 0.005)
        XCTAssertEqual(resolvedLight.green, expectedLight.green, accuracy: 0.005)
        XCTAssertEqual(resolvedLight.blue, expectedLight.blue, accuracy: 0.005)
        XCTAssertEqual(resolvedDark.red, expectedDark.red, accuracy: 0.005)
        XCTAssertEqual(resolvedDark.green, expectedDark.green, accuracy: 0.005)
        XCTAssertEqual(resolvedDark.blue, expectedDark.blue, accuracy: 0.005)
    }

    @MainActor
    func testApplySetsMinimumContrastRatioForAdaptiveAndLightThemes() {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), font: nil)

        TerminalTheme.automatic(isDark: false).apply(to: view)
        XCTAssertEqual(view.minimumContrastRatio, 4.5, accuracy: 0.01)

        TerminalTheme.automatic(isDark: true).apply(to: view)
        XCTAssertEqual(view.minimumContrastRatio, 4.5, accuracy: 0.01)

        TerminalTheme.paper.apply(to: view)
        XCTAssertEqual(view.minimumContrastRatio, 4.5, accuracy: 0.01)

        TerminalTheme.midnight.apply(to: view)
        XCTAssertEqual(view.minimumContrastRatio, 1.0, accuracy: 0.01)

        TerminalTheme.harbor.apply(to: view)
        XCTAssertEqual(view.minimumContrastRatio, 1.0, accuracy: 0.01)
    }

    @MainActor
    func testApplyUpdatesSwiftTermColorSchemeAndNotifiesSubscribers() async {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), font: nil)
        let recorder = ColorSchemeRecorder()
        view.terminalDelegate = recorder
        defer { view.terminalDelegate = nil }

        TerminalTheme.automatic(isDark: false).apply(to: view)
        view.feed(text: "\u{1b}[?996n")
        await drainMainQueue()
        XCTAssertTrue(recorder.sent.contains("\u{1b}[?997;2n"), "Expected light scheme report, got \(recorder.sent)")

        recorder.sent.removeAll()
        view.feed(text: "\u{1b}[?2031h")
        TerminalTheme.automatic(isDark: true).apply(to: view)
        await drainMainQueue()
        XCTAssertTrue(recorder.sent.contains("\u{1b}[?997;1n"), "Expected dark scheme update, got \(recorder.sent)")

        recorder.sent.removeAll()
        TerminalTheme.automatic(isDark: false).apply(to: view)
        await drainMainQueue()
        XCTAssertTrue(recorder.sent.contains("\u{1b}[?997;2n"), "Expected light scheme update, got \(recorder.sent)")
    }

    @MainActor
    func testExistingInstallWithSavedThemeKeepsUserChoice() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: "onboarding.done")
        defaults.set(TerminalTheme.paper.id, forKey: AppearanceSettings.themeKey)

        let upgraded = AppearanceSettings(defaults: defaults, systemIsDark: true)
        XCTAssertEqual(upgraded.themeID, TerminalTheme.paper.id)
        XCTAssertEqual(upgraded.theme, TerminalTheme.paper)
    }

    @MainActor
    func testUpdateSystemAppearanceReappliesOnlyWhenAutomaticChanges() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let appearance = AppearanceSettings(defaults: defaults, systemIsDark: false)
        XCTAssertFalse(appearance.updateSystemAppearance(isDark: false))
        XCTAssertTrue(appearance.updateSystemAppearance(isDark: true))
        XCTAssertEqual(appearance.theme.background, TerminalTheme.midnight.background)

        appearance.themeID = TerminalTheme.harbor.id
        XCTAssertFalse(appearance.updateSystemAppearance(isDark: false))
        XCTAssertEqual(appearance.theme, TerminalTheme.harbor)

        // Switching back to Automatic immediately reflects the tracked light mode.
        appearance.themeID = TerminalTheme.automaticID
        XCTAssertEqual(appearance.theme.background, TerminalTheme.paper.background)
    }

    // MARK: - Toast VoiceOver announcement (U1 #10)

    @MainActor
    func testToastAnnouncementFormatting() {
        let simple = AppModel.Toast(message: AttributedString("Copied"), symbol: "doc.on.doc",
                                    actionTitle: nil, sessionID: nil, action: nil)
        XCTAssertEqual(ToastView.announcementText(for: simple), "Copied")

        let withAction = AppModel.Toast(message: AttributedString("Server on port 3000"), symbol: "network",
                                        actionTitle: "Open", sessionID: nil, action: nil)
        XCTAssertEqual(ToastView.announcementText(for: withAction), "Server on port 3000. Open available.")
    }

    @MainActor
    func testToastSymbolColorFollowsMessageForegroundColor() {
        let plain = AppModel.Toast(message: AttributedString("Copied"), symbol: "doc.on.doc",
                                   actionTitle: nil, sessionID: nil, action: nil)
        XCTAssertNil(ToastView.symbolColor(for: plain))

        var failedMessage = AttributedString("npm test failed (exit 1)")
        failedMessage.swiftUI.foregroundColor = .red
        let failure = AppModel.Toast(message: failedMessage, symbol: "xmark.circle",
                                     actionTitle: "Show", sessionID: nil, action: nil)
        XCTAssertEqual(ToastView.symbolColor(for: failure), .red)
    }

    @MainActor
    func testActionableToastPersistsOnlyWhileVoiceOverIsRunning() {
        let passive = AppModel.Toast(message: AttributedString("Copied"), symbol: "doc.on.doc",
                                     actionTitle: nil, sessionID: nil, action: nil)
        let actionable = AppModel.Toast(message: AttributedString("Server on port 3000"), symbol: "network",
                                        actionTitle: "Open", sessionID: nil, action: {})

        XCTAssertFalse(ToastView.shouldPersistForVoiceOver(passive, voiceOverRunning: true))
        XCTAssertFalse(ToastView.shouldPersistForVoiceOver(passive, voiceOverRunning: false))
        XCTAssertFalse(ToastView.shouldPersistForVoiceOver(actionable, voiceOverRunning: false))
        XCTAssertTrue(ToastView.shouldPersistForVoiceOver(actionable, voiceOverRunning: true))
    }

    @MainActor
    func testToastStacksVerticallyAtAccessibilityDynamicTypeSizes() {
        XCTAssertFalse(ToastView.stacksVertically(for: .medium))
        XCTAssertFalse(ToastView.stacksVertically(for: .large))
        XCTAssertFalse(ToastView.stacksVertically(for: .xxxLarge))
        XCTAssertTrue(ToastView.stacksVertically(for: .accessibility1))
        XCTAssertTrue(ToastView.stacksVertically(for: .accessibility5))
    }

    // MARK: - Helpers

    @MainActor
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    private func makeDefaults() throws -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "dev.pocketbox.tests.theme.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func rgbComponents(of color: UIColor) -> (red: Double, green: Double, blue: Double)? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        return (Double(red), Double(green), Double(blue))
    }
}

@MainActor
private final class ColorSchemeRecorder: TerminalViewDelegate {
    var sent: [String] = []

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        sent.append(String(decoding: data, as: UTF8.self))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
