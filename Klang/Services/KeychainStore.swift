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
    private var cache: [String: String?] = [:]
    private static let jamendoAccount = "jamendo.clientID"
    private static let spotifyAccount = "spotify.clientID"

    /// Jamendo-Client-ID (für die Jamendo-API).
    var jamendoClientID: String? {
        get { value(for: Self.jamendoAccount) }
        set { setValue(newValue, for: Self.jamendoAccount) }
    }

    /// Client-ID einer eigenen Spotify-Developer-App (nur für die Mediathek-Übertragung).
    /// Das Zugriffstoken selbst wird nie gespeichert.
    var spotifyClientID: String? {
        get { value(for: Self.spotifyAccount) }
        set { setValue(newValue, for: Self.spotifyAccount) }
    }

    private func value(for account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cache[account] {
            return cached
        }
        let loaded = KeychainStore.string(for: account)
        cache[account] = .some(loaded)
        return loaded
    }

    private func setValue(_ newValue: String?, for account: String) {
        let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (trimmed?.isEmpty ?? true) ? nil : trimmed
        lock.lock()
        cache[account] = .some(value)
        lock.unlock()
        KeychainStore.set(value, for: account)
    }
}
