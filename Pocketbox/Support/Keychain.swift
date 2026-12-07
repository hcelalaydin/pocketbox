import Foundation
import Security

/// Minimal generic-password Keychain wrapper for user secrets (API keys, tokens).
/// Values never touch UserDefaults or the Linux filesystem; they are injected
/// into new terminal sessions as environment variables only.
nonisolated enum Keychain {
    private static let service = "dev.pocketbox.secrets"

    private struct StatusError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "The Keychain could not complete the operation (error \(status))." }
    }

    private static func query(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    static func set(_ value: String, for key: String) throws {
        let data = Data(value.utf8)
        let match = query(for: key)
        let attributes = [kSecValueData as String: data]
        let status = SecItemUpdate(match as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw StatusError(status: status) }

        var insert = match
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(insert as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw StatusError(status: addStatus) }
    }

    static func get(_ key: String) -> String? {
        try? read(key)
    }

    static func read(_ key: String) throws -> String? {
        var match = query(for: key)
        match[kSecReturnData as String] = true
        match[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(match as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw StatusError(status: status) }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw StatusError(status: errSecDecode)
        }
        return value
    }

    static func delete(_ key: String) throws {
        let status = SecItemDelete(query(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StatusError(status: status) }
    }
}
