import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Schlanker HTTP-Client mit Wiederholungslogik und einheitlicher Fehlerbehandlung.
public struct HTTPClient: Sendable {
    public let session: URLSession
    public let userAgent: String
    public let maxRetries: Int

    public static let defaultUserAgent = "Klang/1.0 (iOS; freie Musik-App)"

    public init(
        session: URLSession = HTTPClient.makeDefaultSession(),
        userAgent: String = HTTPClient.defaultUserAgent,
        maxRetries: Int = 2
    ) {
        self.session = session
        self.userAgent = userAgent
        self.maxRetries = maxRetries
    }

    /// Standard-Session: kurze Timeouts, HTTP-Cache aktiv.
    public static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration)
    }

    /// Lädt Rohdaten. Wiederholt transiente Fehler mit exponentiellem Backoff.
    public func data(from url: URL, headers: [String: String] = [:], timeout: TimeInterval? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let timeout {
            request.timeoutInterval = timeout
        }
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return try await send(request, retryTransientErrors: true)
    }

    /// Führt eine beliebige Anfrage aus (z. B. POST für OAuth).
    /// - Parameter retryTransientErrors: Nur für idempotente Anfragen aktivieren.
    public func send(_ request: URLRequest, retryTransientErrors: Bool = false) async throws -> Data {
        var request = request
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        var attempt = 0
        while true {
            do {
                try Task.checkCancellation()
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw KlangError.network("Ungültige Serverantwort.")
                }
                switch http.statusCode {
                case 200..<300:
                    return data
                case 404:
                    throw KlangError.notFound
                case 429:
                    throw KlangError.rateLimited
                default:
                    throw KlangError.http(status: http.statusCode)
                }
            } catch {
                let klangError = KlangError(error)
                if klangError.isCancellation { throw klangError }
                if retryTransientErrors, attempt < maxRetries, klangError.isRetryable, !Task.isCancelled {
                    attempt += 1
                    let delay = UInt64(pow(2.0, Double(attempt)) * 250_000_000)
                    try? await Task.sleep(nanoseconds: delay)
                    continue
                }
                throw klangError
            }
        }
    }

    /// Lädt und dekodiert JSON.
    public func decode<T: Decodable>(
        _ type: T.Type,
        from url: URL,
        headers: [String: String] = [:],
        decoder: JSONDecoder = JSONDecoder()
    ) async throws -> T {
        let data = try await data(from: url, headers: headers)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw KlangError.decoding(String(describing: error))
        }
    }
}

extension URL {
    /// Baut eine URL aus Basis, Pfad und Query-Parametern.
    /// Ein „+“ in Werten wird korrekt als `%2B` kodiert.
    public static func build(_ base: String, path: String = "", query: [(String, String?)] = []) throws -> URL {
        guard var components = URLComponents(string: base + path) else {
            throw KlangError.invalidURL
        }
        let items = query.compactMap { key, value -> URLQueryItem? in
            guard let value else { return nil }
            return URLQueryItem(name: key, value: value)
        }
        if !items.isEmpty {
            components.queryItems = (components.queryItems ?? []) + items
        }
        if let encoded = components.percentEncodedQuery {
            components.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw KlangError.invalidURL }
        return url
    }

    /// Kodiert einen einzelnen Pfadbestandteil (z. B. Dateinamen mit Leerzeichen).
    public static func encodePathComponent(_ component: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#[]@!$&'()*+,;=")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }
}
