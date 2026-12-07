import Foundation
import Observation
import CoreLocation
import OSLog

/// The Session Journal: where and when terminal sessions and dev servers ran.
/// It is the user-facing feature behind background location; while it is on,
/// iOS keeps the app (and therefore Linux) running in the background.
/// Entries stay on this device, rounded to roughly 100 m.
@Observable
final class SessionJournal {
    struct Entry: Codable, Identifiable, Hashable {
        enum Kind: String, Codable {
            case sessionStarted, serverStarted, recipeRun, backgrounded, commandFinished
        }
        var id = UUID()
        var date: Date
        var kind: Kind
        var detail: String
        var latitude: Double?
        var longitude: Double?

        var coordinate: CLLocationCoordinate2D? {
            guard let latitude, let longitude else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }

        var symbol: String {
            switch kind {
            case .sessionStarted: "terminal"
            case .serverStarted: "network"
            case .recipeRun: "wand.and.stars"
            case .backgrounded: "moon.zzz"
            case .commandFinished: "checkmark.circle"
            }
        }
    }

    private(set) var entries: [Entry] = []
    var clearError: String?
    @ObservationIgnored var currentLocation: CLLocation?
    /// The journal is opt-in: nothing is recorded while it is off.
    @ObservationIgnored var isEnabled = false
    private let storageDirectory: URL
    private let limit = 2000
    /// One writer at a time, in order, so a cleared journal cannot be
    /// overwritten by an older save that finishes later.
    nonisolated private static let saveQueue = DispatchQueue(label: "pocketbox.journal.save", qos: .utility)
    nonisolated private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.pocketbox.app", category: "SessionJournal")

    init(storageDirectory: URL = AppPaths.support) {
        self.storageDirectory = storageDirectory
        entries = Self.saveQueue.sync {
            var url = AppPaths.journal(in: storageDirectory)
            do {
                url = try AppPaths.prepareJournal(in: storageDirectory)
            } catch {
                Self.logger.error("Could not prepare journal storage: \(error.localizedDescription)")
                if !FileManager.default.fileExists(atPath: url.path) {
                    url = AppPaths.legacyJournal(in: storageDirectory)
                }
            }
            guard let data = try? Data(contentsOf: url) else { return [] }
            return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        }
    }

    func record(_ kind: Entry.Kind, _ detail: String) {
        guard isEnabled else { return }
        var entry = Entry(date: Date(), kind: kind, detail: detail)
        if let location = currentLocation, location.horizontalAccuracy >= 0,
           Date().timeIntervalSince(location.timestamp) < 30 * 60 {
            entry.latitude = (location.coordinate.latitude * 1000).rounded() / 1000
            entry.longitude = (location.coordinate.longitude * 1000).rounded() / 1000
        }
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    func clear() {
        do {
            try Self.saveQueue.sync {
                // Remove the legacy copy first so a failed clear leaves the current file intact.
                try Self.removeIfPresent(AppPaths.legacyJournal(in: storageDirectory))
                try Self.removeIfPresent(AppPaths.journal(in: storageDirectory))
            }
            entries.removeAll()
            clearError = nil
        } catch {
            clearError = error.localizedDescription
        }
    }

    private static func removeIfPresent(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            // Already cleared.
        }
    }

    private func save() {
        let snapshot = entries
        let directory = storageDirectory
        Self.saveQueue.async {
            do {
                let url = try AppPaths.prepareJournal(in: directory)
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } catch {
                Self.logger.error("Could not save journal: \(error.localizedDescription)")
            }
        }
    }
}
