import Foundation
import Security

/// Sichere Ablage von API-Schlüsseln in der iOS-Keychain (nie in UserDefaults).
enum KeychainStore {
    private static let service = "de.klang.app.credentials"

    static func string(for account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Speichert oder löscht (bei `nil`/leer) einen Wert.
    @discardableResult
    static func set(_ value: String?, for account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else { return true }
        var attributes = base
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
}

/// Threadsicherer Zugriff auf Zugangsdaten mit Zwischenspeicher
/// (der Katalog fragt die Client-ID aus Hintergrund-Threads ab).
final class CredentialStore: @unchecked Sendable {
    static let shared = CredentialStore()

    private let lock = NSLock()
    private var cachedJamendoID: String?
    private var hasLoadedJamendoID = false
    private static let jamendoAccount = "jamendo.clientID"

    var jamendoClientID: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            if !hasLoadedJamendoID {
                cachedJamendoID = KeychainStore.string(for: Self.jamendoAccount)
                hasLoadedJamendoID = true
            }
            return cachedJamendoID
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
            lock.lock()
            cachedJamendoID = value
            hasLoadedJamendoID = true
            lock.unlock()
            KeychainStore.set(value, for: Self.jamendoAccount)
        }
    }
}
