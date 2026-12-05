import Foundation
import UserNotifications
import UIKit

/// Local notifications for things that happen while the app is in the
/// background: a long command finished, a program asked for attention, a
/// recipe completed. Nothing is ever sent off the device.
@MainActor
final class Notifier {
    private var authorizationRequested = false
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "notifications.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notifications.enabled") }
    }

    func requestAuthorizationIfNeeded() {
        guard !authorizationRequested else { return }
        authorizationRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Posts only when the app is not in the foreground (the terminal already shows it otherwise).
    func post(title: String, body: String, sessionID: UUID? = nil) {
        guard enabled, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = Self.clean(title, limit: 80)
        content.body = Self.clean(body, limit: 240)
        content.sound = .default
        if let sessionID { content.userInfo = ["session": sessionID.uuidString] }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Text from guest programs is untrusted: strip control and bidi characters.
    static func clean(_ text: String, limit: Int) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            !(scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format)
        }
        return String(String.UnicodeScalarView(filtered)).prefix(limit).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
