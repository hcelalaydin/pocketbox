import SwiftUI
import UIKit
import SwiftTerm

/// A terminal colour scheme: background, foreground, cursor and the 16 ANSI colours.
struct TerminalTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let isDark: Bool
    let background: UInt32
    let foreground: UInt32
    let cursor: UInt32
    let selection: UInt32
    let ansi: [UInt32]  // 16 colours

    static let all: [TerminalTheme] = [midnight, paper, harbor, ember, forest, contrast]
    static func named(_ id: String) -> TerminalTheme { all.first { $0.id == id } ?? midnight }

    static let midnight = TerminalTheme(
        id: "midnight", name: "Midnight", isDark: true,
        background: 0x0E1217, foreground: 0xD8DEE9, cursor: 0x34D375, selection: 0x2E3A4A,
        ansi: [0x1B2129, 0xF0606A, 0x34D375, 0xF5C06B, 0x5DA9F6, 0xC792EA, 0x4FD6BE, 0xC8CED8,
               0x55606E, 0xFF7B84, 0x5BEA92, 0xFFD58A, 0x82BDFF, 0xDDB0FF, 0x7BEBD7, 0xFFFFFF])
    static let paper = TerminalTheme(
        id: "paper", name: "Paper", isDark: false,
        background: 0xFAF9F6, foreground: 0x24292F, cursor: 0x0A7D45, selection: 0xD8E4F2,
        ansi: [0x24292F, 0xC62828, 0x1A7F37, 0x9A6700, 0x0B5CD5, 0x8250DF, 0x1B7C83, 0x6E7781,
               0x57606A, 0xE5484D, 0x2DA44E, 0xBF8700, 0x218BFF, 0xA475F9, 0x3192AA, 0x8C959F])
    static let harbor = TerminalTheme(
        id: "harbor", name: "Harbor", isDark: true,
        background: 0x0B1D2A, foreground: 0xCFE3EE, cursor: 0xFFB454, selection: 0x1F3B52,
        ansi: [0x0F2433, 0xF07178, 0xAAD94C, 0xFFB454, 0x59C2FF, 0xD2A6FF, 0x95E6CB, 0xBFCCD6,
               0x4C6779, 0xFF8F94, 0xC2EC6A, 0xFFC979, 0x80D4FF, 0xE1C2FF, 0xB3F2DD, 0xFFFFFF])
    static let ember = TerminalTheme(
        id: "ember", name: "Ember", isDark: true,
        background: 0x1A1412, foreground: 0xEBDBC7, cursor: 0xFE8019, selection: 0x3C2F2A,
        ansi: [0x282220, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xD5C4A1,
               0x7C6F64, 0xFF6B57, 0xCED13D, 0xFFD15C, 0xA3C2B6, 0xE6A3B6, 0xA9D69A, 0xFBF1C7])
    static let forest = TerminalTheme(
        id: "forest", name: "Forest", isDark: true,
        background: 0x111A14, foreground: 0xD3E4D5, cursor: 0x9BE564, selection: 0x24382A,
        ansi: [0x18241C, 0xE06C75, 0x9BE564, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xABB2BF,
               0x4B5E50, 0xFF8A93, 0xB6F584, 0xF2D49B, 0x8AC6F7, 0xDE9CF0, 0x7FD3DD, 0xFFFFFF])
    static let contrast = TerminalTheme(
        id: "contrast", name: "High Contrast", isDark: true,
        background: 0x000000, foreground: 0xFFFFFF, cursor: 0xFFFF00, selection: 0x264F78,
        ansi: [0x000000, 0xFF5555, 0x55FF55, 0xFFFF55, 0x5599FF, 0xFF55FF, 0x55FFFF, 0xE5E5E5,
               0x7F7F7F, 0xFF7777, 0x77FF77, 0xFFFF77, 0x77BBFF, 0xFF77FF, 0x77FFFF, 0xFFFFFF])

    var backgroundColor: SwiftUI.Color { SwiftUI.Color(uiColor: Self.uiColor(background)) }
    var foregroundColor: SwiftUI.Color { SwiftUI.Color(uiColor: Self.uiColor(foreground)) }

    static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    func apply(to view: TerminalView) {
        let colors = ansi.map { hex in
            SwiftTerm.Color(red: UInt16((hex >> 16) & 0xFF) * 257,
                            green: UInt16((hex >> 8) & 0xFF) * 257,
                            blue: UInt16(hex & 0xFF) * 257)
        }
        view.installColors(colors)
        view.nativeBackgroundColor = Self.uiColor(background)
        view.nativeForegroundColor = Self.uiColor(foreground)
        view.caretColor = Self.uiColor(cursor)
        view.selectedTextBackgroundColor = Self.uiColor(selection)
        view.backgroundColor = Self.uiColor(background)
        view.keyboardAppearance = isDark ? .dark : .light
    }
}

/// Fonts offered for the terminal.
enum TerminalFont: String, CaseIterable, Identifiable {
    case system, jetbrains
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .system: "SF Mono"
        case .jetbrains: "JetBrains Mono (Nerd Font)"
        }
    }

    func font(size: CGFloat) -> UIFont {
        switch self {
        case .system: .monospacedSystemFont(ofSize: size, weight: .regular)
        case .jetbrains: UIFont(name: "JetBrainsMonoNFM-Regular", size: size)
            ?? UIFont(name: "JetBrainsMono Nerd Font Mono", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

/// Persisted appearance and terminal behaviour preferences.
@Observable
final class AppearanceSettings {
    var themeID: String { didSet { defaults.set(themeID, forKey: "appearance.theme") } }
    var font: TerminalFont { didSet { defaults.set(font.rawValue, forKey: "appearance.font") } }
    var fontSize: Double { didSet { defaults.set(fontSize, forKey: "appearance.fontSize") } }
    var keepScreenAwake: Bool {
        didSet {
            defaults.set(keepScreenAwake, forKey: "terminal.keepAwake")
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
        }
    }
    var hapticKeys: Bool { didSet { defaults.set(hapticKeys, forKey: "terminal.hapticKeys") } }
    var optionAsMeta: Bool { didSet { defaults.set(optionAsMeta, forKey: "terminal.optionAsMeta") } }
    /// Open web links in the in-app browser (and, in personal builds, the iPad side preview) instead of Safari.
    var openLinksInApp: Bool { didSet { defaults.set(openLinksInApp, forKey: "links.inApp") } }
    /// Hide the key bar when a hardware keyboard is connected.
    var hideKeyBarWithKeyboard: Bool { didSet { defaults.set(hideKeyBarWithKeyboard, forKey: "terminal.hideKeyBarWithKeyboard") } }
    /// Ask before a Linux program scans the local network. Always on in the App Store build.
    var askBeforeNetworkScan: Bool { didSet { defaults.set(askBeforeNetworkScan, forKey: "network.askBeforeScan") } }

    private let defaults = UserDefaults.standard

    init() {
        themeID = defaults.string(forKey: "appearance.theme") ?? TerminalTheme.midnight.id
        font = TerminalFont(rawValue: defaults.string(forKey: "appearance.font") ?? "") ?? .jetbrains
        let size = defaults.double(forKey: "appearance.fontSize")
        fontSize = size > 0 ? size : (UIDevice.current.userInterfaceIdiom == .pad ? 15 : 12)
        keepScreenAwake = defaults.object(forKey: "terminal.keepAwake") as? Bool ?? false
        hapticKeys = defaults.object(forKey: "terminal.hapticKeys") as? Bool ?? true
        optionAsMeta = defaults.object(forKey: "terminal.optionAsMeta") as? Bool ?? true
        openLinksInApp = defaults.object(forKey: "links.inApp") as? Bool ?? true
        hideKeyBarWithKeyboard = defaults.object(forKey: "terminal.hideKeyBarWithKeyboard") as? Bool ?? false
        askBeforeNetworkScan = Distribution.allowsSkippingScanConsent
            ? defaults.object(forKey: "network.askBeforeScan") as? Bool ?? true
            : true
        UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
    }

    var theme: TerminalTheme { TerminalTheme.named(themeID) }
    var uiFont: UIFont { font.font(size: fontSize) }

    func adjustFontSize(by delta: Double) {
        fontSize = min(28, max(8, fontSize + delta))
    }
}
