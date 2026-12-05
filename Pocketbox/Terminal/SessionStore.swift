import Foundation
import Observation

/// The open terminal tabs.
@Observable
final class SessionStore {
    private(set) var sessions: [TerminalSession] = []
    var selectedID: UUID? {
        didSet { for session in sessions { session.isSelected = session.id == selectedID } }
    }

    @ObservationIgnored weak var host: TerminalSessionHost?
    private let environment: LinuxEnvironment
    private let appearance: AppearanceSettings

    init(environment: LinuxEnvironment, appearance: AppearanceSettings) {
        self.environment = environment
        self.appearance = appearance
    }

    var selected: TerminalSession? { sessions.first { $0.id == selectedID } }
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
        selectedID = session.id
        if environment.phase.isRunning { session.start() }
        return session
    }

    func startPendingSessions() {
        for session in sessions where session.status == .starting {
            session.start()
        }
    }

    func close(_ session: TerminalSession) {
        session.close()
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        sessions.remove(at: index)
        if selectedID == session.id {
            selectedID = sessions.indices.contains(index) ? sessions[index].id : sessions.last?.id
        }
    }

    func select(index: Int) {
        guard sessions.indices.contains(index) else { return }
        selectedID = sessions[index].id
    }

    func selectNext(_ step: Int) {
        guard !sessions.isEmpty else { return }
        let current = sessions.firstIndex { $0.id == selectedID } ?? 0
        select(index: (current + step + sessions.count) % sessions.count)
    }

    func move(from source: IndexSet, to destination: Int) {
        sessions.move(fromOffsets: source, toOffset: destination)
    }

    func applyAppearance() {
        for session in sessions { session.applyAppearance(appearance) }
    }
}
