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

    private(set) var variables: [Variable] = []

    init() {
        if let data = try? Data(contentsOf: AppPaths.environment),
           let decoded = try? JSONDecoder().decode([Variable].self, from: data) {
            variables = decoded
        }
    }

    func upsert(_ variable: Variable, secretValue: String?) {
        var stored = variable
        if variable.isSecret {
            if let secretValue { Keychain.set(secretValue, for: variable.keychainKey) }
            stored.value = ""
        } else {
            Keychain.delete(variable.keychainKey)
        }
        if let index = variables.firstIndex(where: { $0.id == variable.id }) {
            variables[index] = stored
        } else {
            variables.append(stored)
        }
        save()
    }

    func remove(_ variable: Variable) {
        Keychain.delete(variable.keychainKey)
        variables.removeAll { $0.id == variable.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(variables) {
            try? data.write(to: AppPaths.environment, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
