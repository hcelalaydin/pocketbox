import Foundation
import Observation
import CoreLocation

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
    @ObservationIgnored var currentLocation: CLLocation?
    /// The journal is opt-in: nothing is recorded while it is off.
    @ObservationIgnored var isEnabled = false
    private let limit = 2000
    /// One writer at a time, in order, so a cleared journal cannot be
    /// overwritten by an older save that finishes later.
    nonisolated private static let saveQueue = DispatchQueue(label: "pocketbox.journal.save", qos: .utility)

    init() {
        if let data = try? Data(contentsOf: AppPaths.journal),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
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
        entries.removeAll()
        save()
    }

    private func save() {
        let snapshot = entries
        Self.saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: AppPaths.journal, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
}
