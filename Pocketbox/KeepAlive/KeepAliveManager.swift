import Foundation
import Observation
import CoreLocation
import UIKit
import BackgroundTasks

/// Keeps Linux alive while the app is in the background, if the user opts in.
///
/// Layer 1, Session Journal (opt-in, free): low-accuracy location updates with
/// the "location" background mode. The journal is the feature; staying alive
/// is the side effect. Works with "While Using" permission.
/// Layer 2, Continued processing (iOS 26+): "Keep running" on a busy tab asks
/// iOS for a BGContinuedProcessingTask with a system progress UI.
///
/// The app works fully without either; denying location changes nothing else.
@Observable
final class KeepAliveManager: NSObject {
    enum AutoStop: Int, CaseIterable, Identifiable {
        case oneHour = 3600, fourHours = 14400, never = 0
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .oneHour: "After 1 hour in background"
            case .fourHours: "After 4 hours in background"
            case .never: "Never"
            }
        }
    }

    var journalEnabled: Bool {
        didSet {
            UserDefaults.standard.set(journalEnabled, forKey: "keepalive.journal")
            journal.isEnabled = journalEnabled
            journalEnabled ? beginIfPossible() : endLocation()
        }
    }
    var autoStop: AutoStop {
        didSet { UserDefaults.standard.set(autoStop.rawValue, forKey: "keepalive.autostop") }
    }
    private(set) var authorization: CLAuthorizationStatus
    private(set) var isUpdatingLocation = false
    private(set) var backgroundSince: Date?
    private(set) var continuedTaskTitle: String?

    @ObservationIgnored let journal: SessionJournal
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var autoStopTimer: Timer?
    @ObservationIgnored private var hasActiveWork: () -> Bool = { false }
    @ObservationIgnored private var continuedTask: BGTask?
    @ObservationIgnored private var continuedProgressTimer: Timer?
    @ObservationIgnored private var continuedRequest: (id: String, progress: () -> (fraction: Double?, done: Bool))?

    static var continuedTaskPrefix: String { (Bundle.main.bundleIdentifier ?? "dev.pocketbox.app") + ".continued" }

    init(journal: SessionJournal) {
        self.journal = journal
        let enabled = UserDefaults.standard.bool(forKey: "keepalive.journal")
        journalEnabled = enabled
        journal.isEnabled = enabled
        // integer(forKey:) would read a missing value as 0, which is .never.
        autoStop = (UserDefaults.standard.object(forKey: "keepalive.autostop") as? Int).flatMap(AutoStop.init) ?? .fourHours
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = 500
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .other
    }

    func configure(hasActiveWork: @escaping () -> Bool) {
        self.hasActiveWork = hasActiveWork
    }

    var permissionDenied: Bool { authorization == .denied || authorization == .restricted }

    /// Called when the user turns the journal on: asks for permission if needed.
    func enableJournal() {
        if authorization == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        journalEnabled = true
    }

    /// Start location updates while there is something worth keeping alive.
    /// Must happen in the foreground: iOS does not allow starting them later.
    func beginIfPossible() {
        guard journalEnabled, !isUpdatingLocation else { return }
        guard authorization == .authorizedWhenInUse || authorization == .authorizedAlways else {
            if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
            return
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
        isUpdatingLocation = true
    }

    private func endLocation() {
        guard isUpdatingLocation else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        isUpdatingLocation = false
        journal.currentLocation = nil // no stale position on later entries
    }

    // MARK: App lifecycle

    func appDidEnterBackground(runningSessions: Int) {
        let enteredBackground = Date()
        backgroundSince = enteredBackground
        if journalEnabled, isUpdatingLocation, runningSessions > 0 {
            journal.record(.backgrounded, "\(runningSessions) session\(runningSessions == 1 ? "" : "s") kept running")
        }
        if isUpdatingLocation, !hasActiveWork(), runningSessions == 0 {
            // Daemons and other guest processes can outlive the last terminal tab.
            Task { [weak self] in
                let hasGuestWork = await Task.detached(priority: .utility) {
                    PBRuntime.shared().processes().contains { Self.isGuestWork(pid: $0.pid, zombie: $0.zombie) }
                }.value
                guard let self, self.backgroundSince == enteredBackground, !hasGuestWork, !self.hasActiveWork() else { return }
                self.endLocation()
            }
        }
        autoStopTimer?.invalidate()
        if autoStop != .never, isUpdatingLocation {
            autoStopTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(autoStop.rawValue), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.endLocation() }
            }
        }
    }

    nonisolated static func isGuestWork(pid: Int32, zombie: Bool) -> Bool {
        pid > 1 && !zombie // PID 1 is the idle guest init.
    }

    func appWillEnterForeground() {
        backgroundSince = nil
        autoStopTimer?.invalidate()
        autoStopTimer = nil
        beginIfPossible()
    }

    // MARK: Continued processing (iOS 26)

    var supportsContinuedProcessing: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// Asks iOS to keep a busy tab running in the background with a progress UI.
    func requestContinuedProcessing(title: String, subtitle: String,
                                    progress: @escaping () -> (fraction: Double?, done: Bool)) -> String? {
        guard #available(iOS 26.0, *) else { return "Needs iOS 26 or later." }
        guard continuedRequest == nil else { return "A background task is already running." }
        let scheduler = BGTaskScheduler.shared
        let identifier = Self.continuedTaskPrefix + "." + UUID().uuidString
        let registered = scheduler.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                self.run(task)
            }
        }
        guard registered else { return "iOS could not register background processing." }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        continuedRequest = (identifier, progress)
        do {
            try scheduler.submit(request)
            continuedTaskTitle = title
            return nil
        } catch {
            continuedRequest = nil
            return "iOS could not start background processing right now (\(error.localizedDescription))."
        }
    }

    @available(iOS 26.0, *)
    private func run(_ task: BGContinuedProcessingTask) {
        let identifier = task.identifier
        guard continuedRequest?.id == identifier, continuedTask == nil else {
            task.setTaskCompleted(success: false)
            return
        }
        continuedTask = task
        task.progress.totalUnitCount = 100
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                self?.finishContinued(identifier: identifier, success: false)
            }
        }
        continuedProgressTimer?.invalidate()
        continuedProgressTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let task = self.continuedTask as? BGContinuedProcessingTask,
                      let request = self.continuedRequest, request.id == identifier else { return }
                let state = request.progress()
                if state.done {
                    task.progress.completedUnitCount = 100
                    self.finishContinued(identifier: identifier, success: true)
                    return
                }
                if let fraction = state.fraction {
                    task.progress.completedUnitCount = Int64(fraction * 100)
                } else {
                    // Keep reporting movement so the system does not treat the task as stalled.
                    task.progress.completedUnitCount = min(95, task.progress.completedUnitCount + 1)
                }
            }
        }
    }

    private func finishContinued(identifier: String, success: Bool) {
        guard let task = continuedTask, task.identifier == identifier else { return }
        continuedProgressTimer?.invalidate()
        continuedProgressTimer = nil
        task.setTaskCompleted(success: success)
        continuedTask = nil
        continuedRequest = nil
        continuedTaskTitle = nil
    }
}

extension KeepAliveManager: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if journalEnabled { beginIfPossible() }
        if permissionDenied { endLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let last = locations.last { journal.currentLocation = last }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // Errors (e.g. no fix indoors) do not matter: staying alive is what counts.
    }
}
