import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Einheitlicher Fehlertyp mit deutschen Fehlermeldungen.
public enum KlangError: Error, Equatable, Sendable, LocalizedError {
    case invalidURL
    case http(status: Int)
    case decoding(String)
    case network(String)
    case offline
    case timeout
    case notFound
    case rateLimited
    case unsupported
    case missingCredentials(String)
    case cancelled
    case notPlayable(String)
    case fileSystem(String)

    /// Wandelt beliebige Fehler (URLError, CancellationError …) in einen `KlangError` um.
    public init(_ error: Error) {
        if let klang = error as? KlangError {
            self = klang
            return
        }
        if error is CancellationError {
            self = .cancelled
            return
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                self = .offline
            case .timedOut:
                self = .timeout
            case .cancelled:
                self = .cancelled
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                self = .network("Der Server ist nicht erreichbar.")
            default:
                self = .network(urlError.localizedDescription)
            }
            return
        }
        self = .network(error.localizedDescription)
    }

    /// Ob ein erneuter Versuch sinnvoll ist.
    public var isRetryable: Bool {
        switch self {
        case .timeout, .rateLimited, .network:
            return true
        case .http(let status):
            return status >= 500
        default:
            return false
        }
    }

    public var isCancellation: Bool { self == .cancelled }

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Die Adresse ist ungültig."
        case .http(let status):
            return "Der Server hat mit Fehler \(status) geantwortet."
        case .decoding:
            return "Die Antwort des Servers konnte nicht gelesen werden."
        case .network(let message):
            return message.isEmpty ? "Netzwerkfehler." : message
        case .offline:
            return "Du bist offline. Verbinde dich mit dem Internet oder höre geladene Musik."
        case .timeout:
            return "Die Anfrage hat zu lange gedauert."
        case .notFound:
            return "Inhalt nicht gefunden."
        case .rateLimited:
            return "Zu viele Anfragen – bitte versuche es gleich noch einmal."
        case .unsupported:
            return "Diese Funktion wird von der Quelle nicht unterstützt."
        case .missingCredentials(let service):
            return "Für \(service) ist ein API-Schlüssel erforderlich."
        case .cancelled:
            return "Abgebrochen."
        case .notPlayable(let reason):
            return reason.isEmpty ? "Dieser Titel kann nicht abgespielt werden." : reason
        case .fileSystem(let message):
            return message
        }
    }
}
