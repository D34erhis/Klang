import Foundation
import MediaPlayer
import StoreKit
import UIKit
import KlangCore

/// Zugang zu Apple Music über das eigene Abo: Berechtigung, Abo-Status und Ländereinstellung.
///
/// Es wird kein Entwickler-Schlüssel gebraucht: Die Wiedergabe übernimmt die Musik-App von Apple,
/// die App fragt nur nach der Berechtigung „Medien & Apple Music“.
///
/// Bewusst mit `SKCloudServiceController` (seit iOS 18 als veraltet markiert, funktioniert aber):
/// Die Nachfolger in MusicKit (`MusicSubscription`, `MusicDataRequest`) brauchen den Dienst „MusicKit“
/// in einem bezahlten Entwicklerkonto – den gibt es beim Signieren mit kostenloser Apple-ID nicht.
@MainActor
@Observable
final class AppleMusicService {
    enum Access: Equatable {
        case notDetermined
        case denied
        case restricted
        case authorized
    }

    /// Ergebnis der Prüfung vor dem Abspielen.
    enum Readiness: Equatable {
        case ready
        case denied
        case restricted
        case noSubscription
        case unavailable

        var message: String {
            switch self {
            case .ready: return ""
            case .denied: return "Erlaube Music den Zugriff auf Apple Music: Einstellungen › Music › Medien & Apple Music."
            case .restricted: return "Apple Music ist auf diesem iPhone eingeschränkt (Bildschirmzeit)."
            case .noSubscription: return "Für ganze Titel brauchst du ein aktives Apple-Music-Abo."
            case .unavailable: return "Apple Music ist gerade nicht erreichbar."
            }
        }
    }

    /// UserDefaults-Schlüssel für das Land des Apple-Music-Kontos (liest der Katalog threadsicher).
    nonisolated static let storefrontKey = "appleMusic.storefront"

    private(set) var access: Access
    /// `true`/`false`, sobald der Abo-Status geprüft wurde.
    private(set) var canPlayCatalog: Bool?
    /// Ländercode des Apple-Music-Kontos (z. B. „de“).
    private(set) var storefront: String?
    private(set) var isChecking = false

    @ObservationIgnored private var lastCapabilityCheck: Date?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        access = Self.currentAccess()
        storefront = defaults.string(forKey: Self.storefrontKey)
    }

    var isAuthorized: Bool { access == .authorized }

    /// Kurzer Status für die Einstellungen.
    var statusText: String {
        switch access {
        case .notDetermined: return "Nicht verbunden"
        case .denied: return "Zugriff nicht erlaubt"
        case .restricted: return "Eingeschränkt"
        case .authorized:
            switch canPlayCatalog {
            case .some(true): return "Verbunden · Abo aktiv"
            case .some(false): return "Verbunden · kein aktives Abo"
            case .none: return "Verbunden"
            }
        }
    }

    nonisolated static func currentAccess() -> Access {
        switch SKCloudServiceController.authorizationStatus() {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    /// Aktualisiert den Status (z. B. nach der Rückkehr aus den Einstellungen).
    func refreshAccess() {
        access = Self.currentAccess()
    }

    /// Fragt bei Bedarf nach der Berechtigung und prüft das Abo – vor dem ersten Abspielen.
    func prepareForPlayback() async -> Readiness {
        if access == .notDetermined {
            access = await requestAccess()
        }
        switch access {
        case .denied, .notDetermined: return .denied
        case .restricted: return .restricted
        case .authorized: break
        }
        let fresh = lastCapabilityCheck.map { Date().timeIntervalSince($0) < 10 * 60 } ?? false
        if canPlayCatalog != true || !fresh {
            await checkCapabilities()
        }
        switch canPlayCatalog {
        case .some(true): return .ready
        case .some(false): return .noSubscription
        // Prüfung gescheitert (z. B. offline): die Musik-App entscheidet selbst.
        case .none: return .ready
        }
    }

    /// „Mit Apple Music verbinden“ in den Einstellungen.
    func connect() async {
        if access == .notDetermined {
            access = await requestAccess()
        }
        if access == .authorized {
            await checkCapabilities()
        }
    }

    private func requestAccess() async -> Access {
        await withCheckedContinuation { continuation in
            SKCloudServiceController.requestAuthorization { _ in
                continuation.resume()
            }
        }
        return Self.currentAccess()
    }

    /// Prüft Abo und Land des Kontos.
    func checkCapabilities() async {
        guard access == .authorized else { return }
        isChecking = true
        defer { isChecking = false }
        let controller = SKCloudServiceController()
        let capabilities: SKCloudServiceCapability? = await withCheckedContinuation { continuation in
            controller.requestCapabilities { capabilities, error in
                continuation.resume(returning: error == nil ? capabilities : nil)
            }
        }
        if let capabilities {
            canPlayCatalog = capabilities.contains(.musicCatalogPlayback)
            lastCapabilityCheck = Date()
        }
        let country: String? = await withCheckedContinuation { continuation in
            controller.requestStorefrontCountryCode { code, _ in
                continuation.resume(returning: code)
            }
        }
        if let country {
            updateStorefront(country)
        }
    }

    private func updateStorefront(_ raw: String) {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code.count == 2, code != storefront else { return }
        storefront = code
        defaults.set(code, forKey: Self.storefrontKey)
        // Anderes Land, andere Verfügbarkeit: Apple-Music-Ergebnisse neu laden.
        Task { await MusicCatalog.shared.clearCaches() }
    }

    /// Öffnet die Musik-App von Apple (z. B. um das Abo zu prüfen).
    func openMusicApp() {
        guard let url = URL(string: "music://") else { return }
        UIApplication.shared.open(url)
    }

    /// Öffnet die Einstellungen der App (Berechtigung „Medien & Apple Music“).
    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
