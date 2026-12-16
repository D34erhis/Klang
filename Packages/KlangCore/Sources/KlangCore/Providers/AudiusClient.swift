import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - DTOs

struct AudiusEnvelope<T: Decodable>: Decodable {
    let data: T
}

struct AudiusArtworkDTO: Decodable {
    let small: String?
    let medium: String?
    let large: String?
    /// Weitere Server, die dieselben Bilder ausliefern.
    let mirrors: [String]?

    enum CodingKeys: String, CodingKey {
        case small = "150x150"
        case medium = "480x480"
        case large = "1000x1000"
        case mirrors
    }

    var artwork: Artwork? {
        Artwork(small: small, medium: medium, large: large, mirrors: mirrors)
    }
}

struct AudiusCoverPhotoDTO: Decodable {
    let medium: String?
    let large: String?
    let mirrors: [String]?

    enum CodingKeys: String, CodingKey {
        case medium = "640x"
        case large = "2000x"
        case mirrors
    }

    /// Größtes Titelbild; die Ersatz-Server werden für die Bild-Pipeline registriert.
    var bestURL: URL? {
        let urls = [large, medium].compactMap { $0.flatMap(URL.init(httpString:)) }
        if let mirrors, !mirrors.isEmpty {
            ArtworkMirrors.shared.register(urls: urls, mirrors: mirrors.compactMap(URL.init(httpString:)))
        }
        return urls.first
    }
}

struct AudiusUserDTO: Decodable {
    let id: String
    let name: String?
    let handle: String?
    let bio: String?
    let location: String?
    let followerCount: Int?
    let trackCount: Int?
    let isVerified: Bool?
    let isDeactivated: Bool?
    let profilePicture: AudiusArtworkDTO?
    let coverPhoto: AudiusCoverPhotoDTO?
}

struct AudiusTrackDTO: Decodable {
    let id: String
    let title: String?
    let duration: Double?
    let genre: String?
    let mood: String?
    let tags: String?
    let description: String?
    let releaseDate: String?
    let createdAt: String?
    let playCount: Int?
    let favoriteCount: Int?
    let artwork: AudiusArtworkDTO?
    let user: AudiusUserDTO?
    let permalink: String?
    let isStreamable: Bool?
    let isStreamGated: Bool?
    let isDownloadable: Bool?
    let isDelete: Bool?
    let isAvailable: Bool?
    let isUnlisted: Bool?
    let allowedApiKeys: JSONPresence?
    let license: String?
    let bpm: Double?
    let musicalKey: String?
}

struct AudiusPlaylistDTO: Decodable {
    let id: String
    let playlistName: String?
    let description: String?
    let isAlbum: Bool?
    let trackCount: Int?
    let totalPlayCount: Int?
    let favoriteCount: Int?
    let artwork: AudiusArtworkDTO?
    let user: AudiusUserDTO?
    let permalink: String?
    let releaseDate: String?
    let createdAt: String?
    let updatedAt: String?
    let isPrivate: Bool?
    let isStreamGated: Bool?
    let isDelete: Bool?
}

struct AudiusAutocompleteDTO: Decodable {
    let tracks: [Lossy<AudiusTrackDTO>]?
    let users: [Lossy<AudiusUserDTO>]?
    let albums: [Lossy<AudiusPlaylistDTO>]?
    let playlists: [Lossy<AudiusPlaylistDTO>]?
}

// MARK: - Client

/// Client für die offene Audius-API (https://docs.audius.org).
/// Es werden nur frei streambare Titel geliefert (keine bezahlpflichtigen oder gesperrten Inhalte).
public final class AudiusClient: Sendable {
    public static let appName = "Klang"
    public static let baseURL = "https://api.audius.co/v1"
    public static let webURL = "https://audius.co"

    public enum TimeRange: String, Sendable, CaseIterable {
        case week
        case month
        case year
        case allTime

        public var displayName: String {
            switch self {
            case .week: return "Diese Woche"
            case .month: return "Dieser Monat"
            case .year: return "Dieses Jahr"
            case .allTime: return "Alle Zeiten"
            }
        }
    }

    public enum SearchSort: String, Sendable {
        case relevant
        case popular
        case recent
    }

    public enum UserTrackSort: String, Sendable {
        case plays
        case date
    }

    /// Ergebnis der Autovervollständigung.
    public struct Suggestions: Sendable {
        public var tracks: [Track]
        public var artists: [Artist]
        public var albums: [Album]
        public var playlists: [Playlist]
    }

    private let http: HTTPClient

    public init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private func request<T: Decodable>(_ path: String, _ query: [(String, String?)] = []) async throws -> T {
        let url = try URL.build(Self.baseURL, path: path, query: query + [("app_name", Self.appName)])
        let envelope = try await http.decode(AudiusEnvelope<T>.self, from: url, decoder: Self.makeDecoder())
        return envelope.data
    }

    // MARK: Tracks

    /// Angesagte Titel (optional nach Genre und Zeitraum).
    public func trendingTracks(genre: String? = nil, time: TimeRange = .week, limit: Int = 50, offset: Int = 0) async throws -> [Track] {
        let items: [Lossy<AudiusTrackDTO>] = try await request("/tracks/trending", [
            ("genre", genre),
            ("time", time.rawValue),
            ("limit", String(limit)),
            ("offset", String(offset))
        ])
        return items.unwrapped().compactMap(Self.mapTrack)
    }

    /// Angesagte Titel inklusive der beteiligten Künstler:innen (nach Followern sortiert).
    public func trendingWithArtists(genre: String? = nil, time: TimeRange = .week, limit: Int = 50) async throws -> (tracks: [Track], artists: [Artist]) {
        let items: [Lossy<AudiusTrackDTO>] = try await request("/tracks/trending", [
            ("genre", genre),
            ("time", time.rawValue),
            ("limit", String(limit))
        ])
        let dtos = items.unwrapped()
        let tracks = dtos.compactMap(Self.mapTrack)
        let artists = dtos
            .compactMap(\.user)
            .compactMap(Self.mapArtist)
            .uniqued(by: \.id)
            .sorted { ($0.followerCount ?? 0) > ($1.followerCount ?? 0) }
        return (tracks, artists)
    }

    /// Angesagte Titel von Newcomer:innen.
    public func undergroundTrendingTracks(limit: Int = 50, offset: Int = 0) async throws -> [Track] {
        let items: [Lossy<AudiusTrackDTO>] = try await request("/tracks/trending/underground", [
            ("limit", String(limit)),
            ("offset", String(offset))
        ])
        return items.unwrapped().compactMap(Self.mapTrack)
    }

    /// Titelsuche mit optionalen Filtern.
    public func searchTracks(
        query: String,
        genre: String? = nil,
        mood: String? = nil,
        sort: SearchSort = .relevant,
        limit: Int = 30,
        offset: Int = 0
    ) async throws -> [Track] {
        let items: [Lossy<AudiusTrackDTO>] = try await request("/tracks/search", [
            ("query", query),
            ("genre", genre),
            ("mood", mood),
            ("sort_method", sort.rawValue),
            ("limit", String(limit)),
            ("offset", String(offset))
        ])
        return items.unwrapped().compactMap(Self.mapTrack)
    }

    public func track(id: String) async throws -> Track {
        let dto: AudiusTrackDTO = try await request("/tracks/\(URL.encodePathComponent(id))")
        guard let track = Self.mapTrack(dto) else {
            throw KlangError.notPlayable("Dieser Titel ist auf Audius nicht frei verfügbar.")
        }
        return track
    }

    /// Stabile Stream-URL (leitet per Redirect auf einen Content-Node weiter).
    public func streamURL(trackID: String) -> URL {
        // swiftlint:disable:next force_unwrapping
        URL(string: "\(Self.baseURL)/tracks/\(URL.encodePathComponent(trackID))/stream?app_name=\(Self.appName)")!
    }

    // MARK: Users / Artists

    public func searchArtists(query: String, limit: Int = 20) async throws -> [Artist] {
        let items: [Lossy<AudiusUserDTO>] = try await request("/users/search", [
            ("query", query),
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapArtist)
    }

    public func artist(id: String) async throws -> Artist {
        let dto: AudiusUserDTO = try await request("/users/\(URL.encodePathComponent(id))")
        guard let artist = Self.mapArtist(dto) else { throw KlangError.notFound }
        return artist
    }

    public func artistTracks(id: String, sort: UserTrackSort = .plays, limit: Int = 20, offset: Int = 0) async throws -> [Track] {
        let items: [Lossy<AudiusTrackDTO>] = try await request("/users/\(URL.encodePathComponent(id))/tracks", [
            ("sort", sort.rawValue),
            ("limit", String(limit)),
            ("offset", String(offset))
        ])
        return items.unwrapped().compactMap(Self.mapTrack)
    }

    public func artistAlbums(id: String, limit: Int = 20) async throws -> [Album] {
        let items: [Lossy<AudiusPlaylistDTO>] = try await request("/users/\(URL.encodePathComponent(id))/albums", [
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapAlbum)
    }

    public func artistPlaylists(id: String, limit: Int = 20) async throws -> [Playlist] {
        let items: [Lossy<AudiusPlaylistDTO>] = try await request("/users/\(URL.encodePathComponent(id))/playlists", [
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapPlaylist)
    }

    public func relatedArtists(id: String, limit: Int = 12) async throws -> [Artist] {
        let items: [Lossy<AudiusUserDTO>] = try await request("/users/\(URL.encodePathComponent(id))/related", [
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapArtist)
    }

    // MARK: Playlists & Albums

    public func searchPlaylists(query: String, limit: Int = 20) async throws -> [Playlist] {
        let items: [Lossy<AudiusPlaylistDTO>] = try await request("/playlists/search", [
            ("query", query),
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapPlaylist)
    }

    public func trendingPlaylists(time: TimeRange = .week, limit: Int = 20) async throws -> [Playlist] {
        let items: [Lossy<AudiusPlaylistDTO>] = try await request("/playlists/trending", [
            ("time", time.rawValue),
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapPlaylist)
    }

    public func trendingAlbums(time: TimeRange = .week, limit: Int = 20) async throws -> [Album] {
        let items: [Lossy<AudiusPlaylistDTO>] = try await request("/playlists/trending", [
            ("time", time.rawValue),
            ("type", "album"),
            ("limit", String(limit))
        ])
        return items.unwrapped().compactMap(Self.mapAlbum)
    }

    /// Lädt Playlist-Metadaten und Titel.
    public func playlistDetail(id: String) async throws -> PlaylistDetail {
        async let metaTask: [Lossy<AudiusPlaylistDTO>] = request("/playlists/\(URL.encodePathComponent(id))")
        async let tracksTask: [Lossy<AudiusTrackDTO>] = request("/playlists/\(URL.encodePathComponent(id))/tracks")
        let meta = try await metaTask.unwrapped()
        let tracks = try await tracksTask.unwrapped().compactMap(Self.mapTrack)
        guard let first = meta.first, let playlist = Self.mapPlaylist(first) else { throw KlangError.notFound }
        return PlaylistDetail(playlist: playlist, tracks: tracks)
    }

    /// Lädt Album-Metadaten und Titel (Audius-Alben sind Playlists mit `is_album`).
    public func albumDetail(id: String) async throws -> AlbumDetail {
        async let metaTask: [Lossy<AudiusPlaylistDTO>] = request("/playlists/\(URL.encodePathComponent(id))")
        async let tracksTask: [Lossy<AudiusTrackDTO>] = request("/playlists/\(URL.encodePathComponent(id))/tracks")
        let meta = try await metaTask.unwrapped()
        var tracks = try await tracksTask.unwrapped().compactMap(Self.mapTrack)
        guard let first = meta.first, var album = Self.makeAlbum(first, force: true) else { throw KlangError.notFound }
        for index in tracks.indices {
            tracks[index].albumTitle = album.title
            tracks[index].albumID = album.id
            tracks[index].trackNumber = index + 1
            if tracks[index].artwork == nil { tracks[index].artwork = album.artwork }
        }
        album.trackCount = tracks.count
        if album.genre == nil {
            album.genre = Self.mostCommon(tracks.compactMap(\.genre))
        }
        return AlbumDetail(album: album, tracks: tracks)
    }

    // MARK: Autocomplete

    public func autocomplete(query: String, limit: Int = 6) async throws -> Suggestions {
        let dto: AudiusAutocompleteDTO = try await request("/search/autocomplete", [
            ("query", query),
            ("limit", String(limit))
        ])
        return Suggestions(
            tracks: (dto.tracks ?? []).unwrapped().compactMap(Self.mapTrack),
            artists: (dto.users ?? []).unwrapped().compactMap(Self.mapArtist),
            albums: (dto.albums ?? []).unwrapped().compactMap { Self.makeAlbum($0, force: true) },
            playlists: (dto.playlists ?? []).unwrapped().compactMap(Self.mapPlaylist)
        )
    }

    // MARK: - Mapping

    static func mapTrack(_ dto: AudiusTrackDTO) -> Track? {
        if dto.isStreamGated == true { return nil }
        if dto.isStreamable == false { return nil }
        if dto.isDelete == true { return nil }
        if dto.isAvailable == false { return nil }
        if dto.allowedApiKeys?.isPresent == true { return nil }
        guard let title = dto.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }

        let artistName = dto.user?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let artwork = dto.artwork?.artwork ?? dto.user?.profilePicture?.artwork
        var extra: [String: String] = [:]
        if let bpm = dto.bpm, bpm > 0 { extra["BPM"] = String(Int(bpm.rounded())) }
        if let key = dto.musicalKey, !key.isEmpty { extra["Tonart"] = key }
        if let tags = dto.tags, !tags.isEmpty {
            extra["Schlagwörter"] = tags.split(separator: ",").prefix(6).joined(separator: ", ")
        }
        let license: License? = (dto.license?.isEmpty == false) ? License(name: dto.license ?? "", url: nil) : nil

        return Track(
            source: .audius,
            sourceID: dto.id,
            title: title,
            artistName: (artistName?.isEmpty == false ? artistName : dto.user?.handle) ?? "Unbekannt",
            artistID: dto.user.map { Track.makeID(source: .audius, sourceID: $0.id) },
            albumTitle: nil,
            albumID: nil,
            duration: dto.duration,
            artwork: artwork,
            streamURL: URL(string: "\(baseURL)/tracks/\(URL.encodePathComponent(dto.id))/stream?app_name=\(appName)"),
            genre: dto.genre?.isEmpty == false ? dto.genre : nil,
            mood: dto.mood?.isEmpty == false ? dto.mood : nil,
            releaseDate: DateParser.parse(dto.releaseDate) ?? DateParser.parse(dto.createdAt),
            trackNumber: nil,
            playCount: dto.playCount,
            favoriteCount: dto.favoriteCount,
            license: license,
            lyrics: nil,
            permalink: dto.permalink.flatMap { URL(string: webURL + $0) },
            isDownloadable: dto.isDownloadable == true,
            isExplicit: false,
            extraInfo: extra
        )
    }

    static func mapArtist(_ dto: AudiusUserDTO) -> Artist? {
        if dto.isDeactivated == true { return nil }
        let name = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let displayName = (name?.isEmpty == false ? name : dto.handle), !displayName.isEmpty else { return nil }
        let cover = dto.coverPhoto?.bestURL
        return Artist(
            source: .audius,
            sourceID: dto.id,
            name: displayName,
            handle: dto.handle,
            artwork: dto.profilePicture?.artwork,
            coverImage: cover,
            bio: dto.bio?.isEmpty == false ? dto.bio : nil,
            location: dto.location?.isEmpty == false ? dto.location : nil,
            followerCount: dto.followerCount,
            trackCount: dto.trackCount,
            isVerified: dto.isVerified == true,
            permalink: dto.handle.flatMap { URL(string: "\(webURL)/\($0)") }
        )
    }

    static func mapPlaylist(_ dto: AudiusPlaylistDTO) -> Playlist? {
        if dto.isPrivate == true || dto.isStreamGated == true || dto.isDelete == true { return nil }
        guard let title = dto.playlistName?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        if let count = dto.trackCount, count == 0 { return nil }
        return Playlist(
            source: .audius,
            sourceID: dto.id,
            title: title,
            curatorName: dto.user?.name ?? dto.user?.handle ?? "Audius",
            curatorID: dto.user.map { Track.makeID(source: .audius, sourceID: $0.id) },
            artwork: dto.artwork?.artwork ?? dto.user?.profilePicture?.artwork,
            notes: dto.description?.isEmpty == false ? dto.description : nil,
            trackCount: dto.trackCount,
            playCount: dto.totalPlayCount,
            favoriteCount: dto.favoriteCount,
            updatedAt: DateParser.parse(dto.updatedAt) ?? DateParser.parse(dto.createdAt),
            permalink: dto.permalink.flatMap { URL(string: webURL + $0) }
        )
    }

    static func mapAlbum(_ dto: AudiusPlaylistDTO) -> Album? {
        makeAlbum(dto, force: false)
    }

    static func makeAlbum(_ dto: AudiusPlaylistDTO, force: Bool) -> Album? {
        if !force && dto.isAlbum != true { return nil }
        if dto.isPrivate == true || dto.isStreamGated == true || dto.isDelete == true { return nil }
        guard let title = dto.playlistName?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        let count = dto.trackCount
        let kind: AlbumKind
        if let count, count <= 2 {
            kind = .single
        } else if let count, count <= 6 {
            kind = .ep
        } else {
            kind = .album
        }
        return Album(
            source: .audius,
            sourceID: dto.id,
            title: title,
            artistName: dto.user?.name ?? dto.user?.handle ?? "Unbekannt",
            artistID: dto.user.map { Track.makeID(source: .audius, sourceID: $0.id) },
            artwork: dto.artwork?.artwork ?? dto.user?.profilePicture?.artwork,
            releaseDate: DateParser.parse(dto.releaseDate) ?? DateParser.parse(dto.createdAt),
            genre: nil,
            trackCount: count,
            notes: dto.description?.isEmpty == false ? dto.description : nil,
            license: nil,
            permalink: dto.permalink.flatMap { URL(string: webURL + $0) },
            kind: kind,
            playCount: dto.totalPlayCount
        )
    }

    static func mostCommon(_ values: [String]) -> String? {
        var counts: [String: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        return counts.max { $0.value < $1.value }?.key
    }
}
