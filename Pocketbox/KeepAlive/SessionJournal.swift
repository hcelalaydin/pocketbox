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
    nonisolated struct Entry: Codable, Identifiable, Hashable, Sendable {
        enum Kind: String, Codable, Sendable {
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
    private(set) var isClearing = false
    var isLoading: Bool { loadTask != nil }
    @ObservationIgnored var currentLocation: CLLocation?
    /// The journal is opt-in: nothing is recorded while it is off.
    @ObservationIgnored var isEnabled = false
    private let storageDirectory: URL
    private let limit = 2000
    private var loadTask: Task<Void, Never>?
    /// One writer at a time, in order, so a cleared journal cannot be
    /// overwritten by an older save that finishes later.
    nonisolated private static let saveQueue = DispatchQueue(label: "pocketbox.journal.save", qos: .utility)
    nonisolated private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.pocketbox.app", category: "SessionJournal")

    init(storageDirectory: URL = AppPaths.support) {
        self.storageDirectory = storageDirectory
        loadTask = Task { [weak self] in
            let stored: [Entry] = await withCheckedContinuation { continuation in
                Self.saveQueue.async {
                    continuation.resume(returning: Self.loadEntries(in: storageDirectory))
                }
            }
            guard let self else { return }
            let recordedDuringLoad = !entries.isEmpty
            entries.append(contentsOf: stored.prefix(limit - entries.count))
            loadTask = nil
            if recordedDuringLoad { save() }
        }
    }

    func waitUntilLoaded() async {
        await loadTask?.value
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
        if !isLoading && !isClearing { save() }
    }

    func clear() async throws {
        guard !isClearing else { return }
        isClearing = true
        await waitUntilLoaded()
        let newestEntryBeforeClear = entries.first?.id
        defer {
            if let newest = entries.first, newest.id != newestEntryBeforeClear { save() }
            isClearing = false
        }

        let directory = storageDirectory
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            Self.saveQueue.async {
                continuation.resume(with: Result {
                    // Remove the legacy copy first so a failed clear leaves the current file intact.
                    try Self.removeIfPresent(AppPaths.legacyJournal(in: directory))
                    try Self.removeIfPresent(AppPaths.journal(in: directory))
                })
            }
        }
        // Records made during deletion are newer than the entries being cleared.
        if let firstCleared = entries.firstIndex(where: { $0.id == newestEntryBeforeClear }) {
            entries.removeSubrange(firstCleared...)
        }
    }

    nonisolated private static func loadEntries(in directory: URL) -> [Entry] {
        var url = AppPaths.journal(in: directory)
        do {
            url = try AppPaths.prepareJournal(in: directory)
        } catch {
            Self.logger.error("Could not prepare journal storage: \(error.localizedDescription)")
            if !FileManager.default.fileExists(atPath: url.path) {
                url = AppPaths.legacyJournal(in: directory)
            }
        }
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    nonisolated private static func removeIfPresent(_ url: URL) throws {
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
