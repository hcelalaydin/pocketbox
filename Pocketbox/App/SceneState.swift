import Foundation
import Observation
import SwiftUI
import UIKit

/// State that belongs to one window. On iPad every window (Split View, Stage
/// Manager, multiple windows) has its own tab, selected terminal, split pane
/// and preview, while the Linux system and the tabs themselves are shared.
@Observable
final class SceneState: Identifiable {
    enum Pane { case primary, secondary }

    let id = UUID()
    var tab: AppModel.Tab = .terminal
    /// Terminal shown in the main pane.
    var selectedID: UUID?
    /// Terminal shown in the second pane (iPad, regular width only).
    var splitID: UUID?
    var focusedPane: Pane = .primary
    var showPalette = false
    var showGuides = false
    var shareText: String?
    let terminalSheets = TerminalSheets()
    /// A guest directory the Files tab should open next ("Show in Files").
    var filesPath: String?
    /// Full in-app browser (SFSafariViewController) for web pages and sign-ins.
    var browserURL: URL?
    /// Live preview next to the terminal on iPad (dev servers).
    var previewURL: URL?
    /// Updated by the views; true when there is room for side-by-side panes.
    var isWide = false
    var phase: ScenePhase = .background
    @ObservationIgnored weak var window: UIWindow?
    /// Bumped when the window becomes active, so it takes its terminals back from other windows.
    var reclaimToken = 0

    var focusedSessionID: UUID? {
        focusedPane == .secondary && isWide ? (splitID ?? selectedID) : selectedID
    }

    var displayedSessionIDs: Set<UUID> {
        guard tab == .terminal else { return [] }
        var ids: Set<UUID> = []
        if let selectedID { ids.insert(selectedID) }
        if isWide, let splitID { ids.insert(splitID) }
        return ids
    }

    var visibleSessionIDs: Set<UUID> {
        guard browserURL == nil, !showPalette, !showGuides, shareText == nil,
              terminalSheets.presented == nil else { return [] }
        return displayedSessionIDs
    }

    func showInSplit(_ id: UUID) {
        guard isWide else {
            show(id)
            return
        }
        guard let selectedID else {
            splitID = nil
            focusedPane = .primary
            show(id)
            return
        }
        guard id != selectedID else { return }
        tab = .terminal
        splitID = id
        focusedPane = .secondary
    }

    /// Puts a session in the focused pane.
    func show(_ id: UUID) {
        tab = .terminal
        if isWide, focusedPane == .secondary, splitID != nil {
            if id == selectedID { selectedID = splitID }
            splitID = id
        } else {
            if id == splitID { splitID = selectedID }
            selectedID = id
        }
    }

    /// Brings the actual terminal view into this window, even if another window holds it.
    func reveal(_ id: UUID) {
        browserURL = nil
        showPalette = false
        showGuides = false
        shareText = nil
        terminalSheets.presented = nil
        show(id)
        reclaimToken += 1
    }
}

struct SceneStateKey: FocusedValueKey {
    typealias Value = SceneState
}

extension FocusedValues {
    var sceneState: SceneState? {
        get { self[SceneStateKey.self] }
        set { self[SceneStateKey.self] = newValue }
    }
}
