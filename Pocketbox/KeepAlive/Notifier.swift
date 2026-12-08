import Foundation
import Observation
import OSLog
import UserNotifications
import UIKit

/// Local notifications for things that happen while the app is in the
/// background: a long command finished, a program asked for attention, a
/// recipe completed. Nothing is ever sent off the device.
@MainActor
@Observable
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.pocketbox.app", category: "Notifications")
    @ObservationIgnored private var requestingAuthorization = false
    @ObservationIgnored var onOpenSession: ((UUID) -> Void)?
    private var authorizationStatus: UNAuthorizationStatus = .notDetermined

    var enabled = UserDefaults.standard.object(forKey: "notifications.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "notifications.enabled") }
    }
    var systemPermissionDenied: Bool { authorizationStatus == .denied }
    var systemPermissionGranted: Bool { Self.allowsDelivery(authorizationStatus) }

    static func allowsDelivery(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    func refreshSystemPermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard !Task.isCancelled else { return }
        authorizationStatus = settings.authorizationStatus
    }

    func requestAuthorizationIfNeeded() {
        guard enabled, !requestingAuthorization else { return }
        requestingAuthorization = true
        Task {
            defer { requestingAuthorization = false }
            await refreshSystemPermission()
            guard enabled, authorizationStatus == .notDetermined else { return }
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                Self.logger.error("Notification authorization failed: \(error.localizedDescription)")
            }
            await refreshSystemPermission()
        }
    }

    /// Posts while the app is inactive or in the background.
    func post(title: String, body: String, sessionID: UUID? = nil) {
        guard enabled, UIApplication.shared.applicationState != .active else { return }
        Task {
            await refreshSystemPermission()
            guard enabled, systemPermissionGranted, UIApplication.shared.applicationState != .active else { return }
            let content = UNMutableNotificationContent()
            content.title = Self.clean(title, limit: 80)
            content.body = Self.clean(body, limit: 240)
            content.sound = .default
            if let sessionID { content.userInfo = ["session": sessionID.uuidString] }
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                Self.logger.error("Notification delivery failed: \(error.localizedDescription)")
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await MainActor.run {
            Self.presentationOptions(for: UIApplication.shared.applicationState)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let value = response.notification.request.content.userInfo["session"] as? String,
              let sessionID = UUID(uuidString: value) else { return }
        await MainActor.run { onOpenSession?(sessionID) }
    }

    static func presentationOptions(for state: UIApplication.State) -> UNNotificationPresentationOptions {
        state == .active ? [] : [.banner, .list, .sound]
    }

    static func sessionName(title: String, purpose: String) -> String {
        let name = clean(title, limit: 60)
        if !name.isEmpty { return name }
        let fallback = clean(purpose, limit: 60)
        return fallback.isEmpty ? "Terminal" : fallback
    }

    /// Text from guest programs is untrusted: strip control and bidi characters.
    static func clean(_ text: String, limit: Int) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            !(scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format)
        }
        return String(String.UnicodeScalarView(filtered)).prefix(limit).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
