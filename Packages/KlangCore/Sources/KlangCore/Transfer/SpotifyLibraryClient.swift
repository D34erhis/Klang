import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Liest Playlists und gespeicherte Titel aus dem eigenen Spotify-Konto (Spotify Web API, nur Lesezugriff).
///
/// - Anmeldung: OAuth 2.0 „Authorization Code“ mit PKCE – ohne Client-Secret.
///   Die Client-ID stammt aus einer eigenen, kostenlosen App im Spotify-Developer-Dashboard
///   (Redirect-URI `klang://spotify-callback`).
/// - Das Zugriffstoken wird nur im Arbeitsspeicher gehalten und nie gespeichert.
/// - Es werden ausschließlich Metadaten gelesen; Audio wird nicht von Spotify geladen.
public struct SpotifyLibraryClient: Sendable {
    public static let redirectURI = "klang://spotify-callback"
    public static let callbackScheme = "klang"
    public static let scopes = "playlist-read-private playlist-read-collaborative user-library-read"
    static let apiHost = "api.spotify.com"

    public struct Authorization: Sendable {
        public let url: URL
        public let state: String
        public let pkce: PKCEPair
    }

    public struct Token: Sendable, Equatable {
        public let accessToken: String
        public let expiresAt: Date

        public init(accessToken: String, expiresAt: Date) {
            self.accessToken = accessToken
            self.expiresAt = expiresAt
        }

        public var isExpired: Bool { Date() >= expiresAt.addingTimeInterval(-30) }
    }

    public struct User: Sendable, Equatable {
        public let id: String
        public let displayName: String?
    }

    public struct PlaylistSummary: Sendable, Identifiable, Hashable {
        public let id: String
        public let name: String
        public let details: String?
        public let ownerName: String?
        /// Eigene oder gemeinsame Playlist – nur deren Inhalt gibt Spotify im Entwicklungsmodus heraus.
        public let isOwnOrCollaborative: Bool
        public let trackCount: Int?
    }

    public let clientID: String
    private let http: HTTPClient

    public init(clientID: String, http: HTTPClient = HTTPClient()) {
        self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.http = http
    }

    /// Prüft das Format einer Client-ID (32 Hexadezimalzeichen).
    public static func isValidClientID(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count == 32 && trimmed.allSatisfy(\.isHexDigit)
    }

    // MARK: - Anmeldung

    /// Erzeugt die Anmeldeseite samt PKCE-Daten und Zufallswert gegen CSRF.
    public func makeAuthorization() throws -> Authorization {
        let pkce = PKCEPair.generate()
        let state = RandomToken.make(length: 24)
        let url = try URL.build("https://accounts.spotify.com", path: "/authorize", query: [
            ("client_id", clientID),
            ("response_type", "code"),
            ("redirect_uri", Self.redirectURI),
            ("code_challenge_method", "S256"),
            ("code_challenge", pkce.challenge),
            ("scope", Self.scopes),
            ("state", state)
        ])
        return Authorization(url: url, state: state, pkce: pkce)
    }

    /// Wertet die Rückleitung aus und tauscht den Code gegen ein Zugriffstoken.
    public func completeAuthorization(callbackURL: URL, authorization: Authorization) async throws -> Token {
        let items = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = items.first(where: { $0.name == "error" })?.value {
            if error == "access_denied" { throw KlangError.cancelled }
            throw KlangError.network("Spotify hat die Anmeldung abgelehnt (\(error)).")
        }
        guard items.first(where: { $0.name == "state" })?.value == authorization.state else {
            throw KlangError.network("Die Antwort von Spotify konnte nicht überprüft werden. Bitte verbinde dich erneut.")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw KlangError.network("Spotify hat keinen Anmeldecode geliefert.")
        }
        return try await exchange(code: code, verifier: authorization.pkce.verifier)
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int?
    }

    func exchange(code: String, verifier: String) async throws -> Token {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else { throw KlangError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Self.formEncoded([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", Self.redirectURI),
            ("client_id", clientID),
            ("code_verifier", verifier)
        ])
        let data: Data
        do {
            data = try await http.send(request)
        } catch KlangError.http(let status) where status == 400 || status == 401 {
            throw KlangError.network("Spotify hat die Anmeldung nicht akzeptiert. Prüfe die Client-ID und ob die Redirect-URI „\(Self.redirectURI)“ im Spotify-Developer-Dashboard eingetragen ist.")
        }
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw KlangError.decoding("Spotify-Token")
        }
        return Token(
            accessToken: response.access_token,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in ?? 3600))
        )
    }

    static func formEncoded(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    // MARK: - Datenabruf

    public func currentUser(token: Token) async throws -> User {
        let dto: UserDTO = try await get(Self.apiURL("/v1/me"), token: token)
        return User(id: dto.id, displayName: dto.display_name)
    }

    /// Alle Playlists des Kontos (eigene und gefolgte).
    public func playlists(token: Token, user: User) async throws -> [PlaylistSummary] {
        var url: URL? = try Self.apiURL("/v1/me/playlists", query: [("limit", "50")])
        var result: [PlaylistSummary] = []
        var pages = 0
        while let current = url, pages < 100 {
            let page: PagingDTO<PlaylistDTO> = try await get(current, token: token)
            for playlist in page.items?.unwrapped() ?? [] {
                result.append(PlaylistSummary(
                    id: playlist.id,
                    name: playlist.name?.nonEmpty ?? "Playlist",
                    details: playlist.description?.strippingHTML.nonEmpty,
                    ownerName: playlist.owner?.display_name,
                    isOwnOrCollaborative: playlist.owner?.id == user.id || playlist.collaborative == true,
                    trackCount: playlist.items?.total ?? playlist.tracks?.total
                ))
            }
            url = Self.nextURL(page.next)
            pages += 1
        }
        return result
    }

    /// Titel einer Playlist (Endpunkt `/items`, Ersatz für das frühere `/tracks`).
    public func playlistEntries(playlistID: String, token: Token) async throws -> [TransferEntry] {
        let path = "/v1/playlists/\(URL.encodePathComponent(playlistID))"
        do {
            return try await collectEntries(from: Self.apiURL(path + "/items", query: [("limit", "100")]), token: token)
        } catch KlangError.notFound {
            // Fallback für ältere API-Stände
            return try await collectEntries(from: Self.apiURL(path + "/tracks", query: [("limit", "100")]), token: token)
        }
    }

    /// Gespeicherte Titel („Lieblingssongs“).
    public func likedSongs(token: Token) async throws -> [TransferEntry] {
        try await collectEntries(from: Self.apiURL("/v1/me/tracks", query: [("limit", "50")]), token: token)
    }

    /// Lädt die ausgewählten Playlists (und optional die Lieblingssongs) als Übertragungsdaten.
    /// Fehler einzelner Playlists werden als Hinweis gesammelt, statt alles abzubrechen.
    public func loadLibrary(
        token: Token,
        playlists: [PlaylistSummary],
        includeLikedSongs: Bool,
        progress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> TransferParseResult {
        var result = TransferParseResult()
        let total = playlists.count + (includeLikedSongs ? 1 : 0)
        var completed = 0

        if includeLikedSongs {
            progress?(completed, total, "Lieblingssongs")
            let entries = try await likedSongs(token: token)
            if !entries.isEmpty {
                result.playlists.append(TransferPlaylist(
                    id: "spotify|liked",
                    name: "Lieblingssongs",
                    details: "Gespeicherte Titel aus deinem Spotify-Konto",
                    kind: .likedSongs,
                    service: .spotify,
                    entries: entries
                ))
            }
            completed += 1
        }

        for playlist in playlists {
            try Task.checkCancellation()
            progress?(completed, total, playlist.name)
            do {
                let entries = try await playlistEntries(playlistID: playlist.id, token: token)
                result.playlists.append(TransferPlaylist(
                    id: "spotify|\(playlist.id)",
                    name: playlist.name,
                    details: playlist.details,
                    kind: .playlist,
                    service: .spotify,
                    entries: entries
                ))
            } catch {
                let klangError = KlangError(error)
                if klangError.isCancellation || klangError == Self.sessionExpired {
                    throw klangError
                }
                if klangError == .http(status: 403) || klangError == .notFound {
                    result.warnings.append("„\(playlist.name)“: Spotify gibt den Inhalt fremder Playlists nicht heraus. Kopiere sie in Spotify in eine eigene Playlist oder nutze den Spotify-Datenexport.")
                } else {
                    result.warnings.append("„\(playlist.name)“ konnte nicht geladen werden: \(klangError.localizedDescription)")
                }
            }
            completed += 1
        }
        progress?(completed, total, "")
        return result
    }

    // MARK: - Interna

    private func collectEntries(from start: URL, token: Token) async throws -> [TransferEntry] {
        var url: URL? = start
        var entries: [TransferEntry] = []
        var pages = 0
        while let current = url, pages < 400 {
            try Task.checkCancellation()
            let page: PagingDTO<ItemDTO> = try await get(current, token: token)
            for item in page.items?.unwrapped() ?? [] {
                if let entry = item.content.flatMap(Self.entry(from:)) {
                    entries.append(entry)
                }
            }
            url = Self.nextURL(page.next)
            pages += 1
        }
        return entries
    }

    static func entry(from track: TrackDTO) -> TransferEntry? {
        if let type = track.type, type != "track" { return nil }
        guard let title = track.name?.nonEmpty else { return nil }
        let artists = (track.artists ?? []).compactMap { $0.name?.nonEmpty }
        return TransferEntry(
            title: title,
            artist: artists.joined(separator: ", "),
            album: track.album?.name,
            duration: track.duration_ms.map { TimeInterval($0) / 1000 },
            isrc: track.external_ids?.isrc
        )
    }

    /// Folgt nur Links zur Spotify-API (das Token wird nie an andere Server gesendet).
    static func nextURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host == apiHost else { return nil }
        return url
    }

    static func apiURL(_ path: String, query: [(String, String?)] = []) throws -> URL {
        try URL.build("https://\(apiHost)", path: path, query: query)
    }

    private func get<T: Decodable>(_ url: URL, token: Token) async throws -> T {
        guard !token.isExpired else { throw Self.sessionExpired }
        let headers = ["Authorization": "Bearer \(token.accessToken)"]
        var attempt = 0
        while true {
            do {
                return try await http.decode(T.self, from: url, headers: headers)
            } catch KlangError.http(let status) where status == 401 {
                throw Self.sessionExpired
            } catch KlangError.rateLimited where attempt < 4 {
                // Spotify begrenzt Anfragen pro 30-Sekunden-Fenster – geduldig erneut versuchen.
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000)
            }
        }
    }

    static let sessionExpired = KlangError.network("Die Spotify-Sitzung ist abgelaufen. Bitte verbinde dich erneut.")

    // MARK: - DTOs (fehlertolerant, alte und neue Feldnamen)

    struct UserDTO: Decodable {
        let id: String
        let display_name: String?
    }

    struct PagingDTO<Item: Decodable>: Decodable {
        let items: [Lossy<Item>]?
        let next: String?
        let total: Int?
    }

    struct CountDTO: Decodable {
        let total: Int?
    }

    struct PlaylistDTO: Decodable {
        struct Owner: Decodable {
            let id: String?
            let display_name: String?
        }

        let id: String
        let name: String?
        let description: String?
        let owner: Owner?
        let collaborative: Bool?
        let tracks: CountDTO?
        let items: CountDTO?

        enum CodingKeys: String, CodingKey {
            case id, name, description, owner, collaborative, tracks, items
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try? container.decodeIfPresent(String.self, forKey: .name)
            description = try? container.decodeIfPresent(String.self, forKey: .description)
            owner = try? container.decodeIfPresent(Owner.self, forKey: .owner)
            collaborative = try? container.decodeIfPresent(Bool.self, forKey: .collaborative)
            tracks = try? container.decodeIfPresent(CountDTO.self, forKey: .tracks)
            items = try? container.decodeIfPresent(CountDTO.self, forKey: .items)
        }
    }

    /// Eintrag einer Playlist bzw. der gespeicherten Titel: früher `track`, seit 2026 `item`.
    struct ItemDTO: Decodable {
        let content: TrackDTO?

        enum CodingKeys: String, CodingKey {
            case track, item
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let item = try? container.decodeIfPresent(TrackDTO.self, forKey: .item)
            let track = try? container.decodeIfPresent(TrackDTO.self, forKey: .track)
            content = item ?? track
        }
    }

    struct TrackDTO: Decodable {
        struct Named: Decodable {
            let name: String?
        }

        struct ExternalIDs: Decodable {
            let isrc: String?
        }

        let name: String?
        let type: String?
        let duration_ms: Int?
        let artists: [Named]?
        let album: Named?
        let external_ids: ExternalIDs?
    }
}
