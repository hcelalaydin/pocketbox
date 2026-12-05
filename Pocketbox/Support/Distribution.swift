import Foundation

/// What differs between the App Store build (Release, `APP_STORE`) and personal builds
/// (Debug, installed from Xcode). Everything here is decided at compile time, so the
/// App Store build contains no switch that turns these features back on (guideline 2.5.19).
/// See docs/review/APP_STORE_AUDIT.md.
enum Distribution {
    #if APP_STORE
    static let isAppStore = true
    #else
    static let isAppStore = false
    #endif

    /// Guideline 2.5.2: pages served by the user's own dev servers open in the Safari app,
    /// never inside Pocketbox (no in-app preview pane, no Safari sheet for local addresses).
    static var previewsLocalServersInApp: Bool { !isAppStore }

    /// Guideline 4.7.3: a Linux program that asks for a network scan needs the user's
    /// consent each time. Personal builds may turn the question off.
    static var allowsSkippingScanConsent: Bool { !isAppStore }
}
