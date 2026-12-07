import Foundation
import Observation

/// User-defined environment variables injected into every new terminal tab.
/// Secret values live in the Keychain; only their names are stored on disk.
@Observable
final class EnvironmentSettings {
    struct Variable: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        var value: String
        var isSecret: Bool

        var keychainKey: String { "env.\(id.uuidString)" }
    }

    enum EditError: LocalizedError {
        case invalidName, duplicateName, missingSecret, recoveryFailed

        var errorDescription: String? {
            switch self {
            case .invalidName: "Use letters, digits and _ only. Start with a letter or _."
            case .duplicateName: "A variable with this name already exists."
            case .missingSecret: "Enter a value for this secret."
            case .recoveryFailed: "The change could only be saved in part. Review your variables before trying again."
            }
        }
    }

    private(set) var variables: [Variable] = []

    init() {
        if let data = try? Data(contentsOf: AppPaths.environment),
           let decoded = try? JSONDecoder().decode([Variable].self, from: data) {
            variables = decoded
        }
    }

    static func validationError(for draft: Variable, in variables: [Variable], hasStoredSecret: Bool) -> EditError? {
        guard Formatting.isValidEnvName(draft.name) else { return .invalidName }
        guard !variables.contains(where: { $0.id != draft.id && $0.name == draft.name }) else { return .duplicateName }
        if draft.isSecret && draft.value.isEmpty && !hasStoredSecret { return .missingSecret }
        return nil
    }

    static func prepare(_ draft: Variable, in variables: [Variable], storedSecret: String?) throws -> (variable: Variable, secret: String?) {
        let wasSecret = variables.contains { $0.id == draft.id && $0.isSecret }
        let currentValue = wasSecret ? (storedSecret ?? "") : ""
        if let error = validationError(for: draft, in: variables, hasStoredSecret: !currentValue.isEmpty) {
            throw error
        }
        let value = draft.value.isEmpty && wasSecret ? currentValue : draft.value
        var stored = draft
        stored.value = draft.isSecret ? "" : value
        return (stored, draft.isSecret ? value : nil)
    }

    func upsert(_ draft: Variable) throws {
        let index = variables.firstIndex { $0.id == draft.id }
        let wasSecret = index.map { variables[$0].isSecret } ?? false
        let key = draft.keychainKey
        let oldSecret = draft.isSecret || wasSecret ? try Keychain.read(key) : nil
        let edit = try Self.prepare(draft, in: variables, storedSecret: oldSecret)
        var updated = variables
        if let index { updated[index] = edit.variable } else { updated.append(edit.variable) }

        if let secret = edit.secret, secret != oldSecret {
            // Publish secret metadata only once its Keychain value is available.
            try Keychain.set(secret, for: key)
            do {
                try commit(updated)
            } catch {
                do {
                    if let oldSecret { try Keychain.set(oldSecret, for: key) } else { try Keychain.delete(key) }
                } catch {
                    throw EditError.recoveryFailed
                }
                throw error
            }
        } else {
            try commit(updated, deletingSecret: wasSecret && !draft.isSecret ? key : nil)
        }
    }

    func remove(_ variable: Variable) throws {
        guard let stored = variables.first(where: { $0.id == variable.id }) else { return }
        try commit(variables.filter { $0.id != variable.id }, deletingSecret: stored.isSecret ? stored.keychainKey : nil)
    }

    private func commit(_ updated: [Variable], deletingSecret key: String? = nil) throws {
        guard updated != variables else { return }
        try write(updated)
        if let key {
            // Keep the old secret until any plain replacement is on disk.
            do {
                try Keychain.delete(key)
            } catch {
                do {
                    try write(variables)
                } catch {
                    variables = updated
                    throw EditError.recoveryFailed
                }
                throw error
            }
        }
        variables = updated
    }

    private func write(_ variables: [Variable]) throws {
        let data = try JSONEncoder().encode(variables)
        try data.write(to: AppPaths.environment, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
