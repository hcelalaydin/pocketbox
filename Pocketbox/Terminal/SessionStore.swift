import Foundation
import Observation

/// The open terminal tabs.
@Observable
final class SessionStore {
    private(set) var sessions: [TerminalSession] = []

    @ObservationIgnored weak var host: TerminalSessionHost?
    private let environment: LinuxEnvironment
    private let appearance: AppearanceSettings

    init(environment: LinuxEnvironment, appearance: AppearanceSettings) {
        self.environment = environment
        self.appearance = appearance
    }

    func session(_ id: UUID?) -> TerminalSession? {
        guard let id else { return nil }
        return sessions.first { $0.id == id }
    }

    var busyCount: Int { sessions.filter { $0.activity.isBusy || $0.progress != nil }.count }
    var aliveCount: Int { sessions.filter(\.isAlive).count }

    /// Opens a new tab. Starts immediately when Linux is running; otherwise the
    /// tab starts as soon as it is (see `startPendingSessions`).
    @discardableResult
    func open(purpose: String = "Shell", command: String? = nil, directory: String? = nil,
              extraEnvironment: [String: String] = [:]) -> TerminalSession {
        let session = TerminalSession(purpose: purpose, command: command, startDirectory: directory,
                                      environment: environment, appearance: appearance,
                                      extraEnvironment: extraEnvironment)
        session.host = host
        sessions.append(session)
        if environment.phase.isRunning { session.start() }
        return session
    }

    func startPendingSessions() {
        for session in sessions where session.status == .starting {
            session.start()
        }
    }

    /// Use AppModel.close, which also updates the windows showing it.
    func close(_ session: TerminalSession) {
        session.close()
        sessions.removeAll { $0.id == session.id }
    }

    func id(at index: Int) -> UUID? {
        sessions.indices.contains(index) ? sessions[index].id : nil
    }

    func id(after current: UUID?, step: Int) -> UUID? {
        guard !sessions.isEmpty else { return nil }
        let index = sessions.firstIndex { $0.id == current } ?? 0
        return sessions[(index + step + sessions.count) % sessions.count].id
    }

    func move(from source: IndexSet, to destination: Int) {
        sessions.move(fromOffsets: source, toOffset: destination)
    }

    func applyAppearance() {
        for session in sessions { session.applyAppearance(appearance) }
    }
}
