import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - DTOs

struct JamendoEnvelope<T: Decodable>: Decodable {
    struct Headers: Decodable {
        let status: String?
        let code: FlexibleInt?
        let errorMessage: String?
        let resultsCount: FlexibleInt?
    }

    let headers: Headers
    let results: [Lossy<T>]?
}

struct JamendoTrackDTO: Decodable {
    struct MusicInfo: Decodable {
        struct Tags: Decodable {
            let genres: [String]?
            let instruments: [String]?
            let vartags: [String]?
        }
        let vocalinstrumental: String?
        let lang: String?
        let speed: String?
        let tags: Tags?
    }

    let id: FlexibleString
    let name: String?
    let duration: FlexibleInt?
    let artistId: FlexibleString?
    let artistName: String?
    let albumName: String?
    let albumId: FlexibleString?
    let albumImage: String?
    let image: String?
    let audio: String?
    let audiodownloadAllowed: FlexibleString?
    let licenseCcurl: String?
    let position: FlexibleInt?
    let releasedate: String?
    let shareurl: String?
    let lyrics: String?
    let musicinfo: MusicInfo?
}

struct JamendoAlbumDTO: Decodable {
    let id: FlexibleString
    let name: String?
    let releasedate: String?
    let artistId: FlexibleString?
    let artistName: String?
    let image: String?
    let shareurl: String?
    let tracks: [Lossy<JamendoTrackDTO>]?
}

struct JamendoArtistDTO: Decodable {
    let id: FlexibleString
    let name: String?
    let website: String?
    let image: String?
    let shareurl: String?
    let joindate: String?
    let tracks: [Lossy<JamendoTrackDTO>]?
    let albums: [Lossy<JamendoAlbumDTO>]?
}

struct JamendoPlaylistDTO: Decodable {
    let id: FlexibleString
    let name: String?
    let userName: String?
    let creationdate: String?
    let shareurl: String?
    let tracks: [Lossy<JamendoTrackDTO>]?
}

// MARK: - Client

/// Client für die Jamendo-API v3 (https://developer.jamendo.com).
/// Benötigt eine kostenlose Client-ID, die der Nutzer in den Einstellungen hinterlegt (Keychain).
public final class JamendoClient: Sendable {
    public static let baseURL = "https://api.jamendo.com/v3.0"
    public static let developerPortal = URL(string: "https://devportal.jamendo.com")

    public enum Order: String, Sendable {
        case relevance
        case popularWeek = "popularity_week"
        case popularMonth = "popularity_month"
        case popularTotal = "popularity_total"
        case newest = "releasedate_desc"
    }

    private let http: HTTPClient
    private let clientIDProvider: @Sendable () -> String?

    public init(http: HTTPClient = HTTPClient(), clientIDProvider: @escaping @Sendable () -> String?) {
        self.http = http
        self.clientIDProvider = clientIDProvider
    }

    /// Ob eine Client-ID hinterlegt ist.
    public var isConfigured: Bool {
        (clientIDProvider()?.trimmingCharacters(in: .whitespaces).isEmpty == false)
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private func request<T: Decodable>(_ path: String, _ query: [(String, String?)], clientID overrideID: String? = nil) async throws -> [T] {
        guard let clientID = (overrideID ?? clientIDProvider())?.trimmingCharacters(in: .whitespaces), !clientID.isEmpty else {
            throw KlangError.missingCredentials("Jamendo")
        }
        let url = try URL.build(Self.baseURL, path: path, query: [("client_id", clientID), ("format", "json")] + query)
        let envelope = try await http.decode(JamendoEnvelope<T>.self, from: url, decoder: Self.makeDecoder())
        if let status = envelope.headers.status, status != "success" {
            if envelope.headers.code?.value == 5 {
                throw KlangError.missingCredentials("Jamendo (ungültige Client-ID)")
            }
            throw KlangError.network(envelope.headers.errorMessage ?? "Jamendo-Fehler")
        }
        return (envelope.results ?? []).unwrapped()
    }

    /// Prüft eine Client-ID.
    public func validate(clientID: String) async -> Bool {
        do {
            let _: [JamendoTrackDTO] = try await request("/tracks/", [("limit", "1")], clientID: clientID)
            return true
        } catch {
            return false
        }
    }

    // MARK: Tracks

    public func searchTracks(query: String?, tag: String? = nil, order: Order = .relevance, limit: Int = 30, offset: Int = 0) async throws -> [Track] {
        let resolvedOrder: Order = (query?.isEmpty ?? true) && order == .relevance ? .popularWeek : order
        let items: [JamendoTrackDTO] = try await request("/tracks/", [
            ("search", query?.isEmpty == false ? query : nil),
            ("fuzzytags", tag),
            ("order", resolvedOrder.rawValue),
            ("include", "musicinfo licenses lyrics"),
            ("audioformat", "mp32"),
            ("imagesize", "600"),
            ("limit", String(limit)),
            ("offset", String(offset))
        ])
        return items.compactMap { Self.mapTrack($0) }
    }

    // MARK: Albums

    public func searchAlbums(query: String, limit: Int = 20) async throws -> [Album] {
        let items: [JamendoAlbumDTO] = try await request("/albums/", [
            ("namesearch", query),
            ("imagesize", "600"),
            ("order", "popularity_total"),
            ("limit", String(limit))
        ])
        return items.compactMap(Self.mapAlbum)
    }

    public func popularAlbums(limit: Int = 20) async throws -> [Album] {
        let items: [JamendoAlbumDTO] = try await request("/albums/", [
            ("imagesize", "600"),
            ("order", "popularity_week"),
            ("limit", String(limit))
        ])
        return items.compactMap(Self.mapAlbum)
    }

    public func albumDetail(id: String) async throws -> AlbumDetail {
        let items: [JamendoAlbumDTO] = try await request("/albums/tracks/", [
            ("id", id),
            ("imagesize", "600"),
            ("audioformat", "mp32"),
            ("include", "musicinfo lyrics")
        ])
        guard let dto = items.first, let album = Self.mapAlbum(dto) else { throw KlangError.notFound }
        let tracks = (dto.tracks ?? []).unwrapped().compactMap { Self.mapTrack($0, album: album) }
        var resolved = album
        resolved.trackCount = tracks.count
        if resolved.genre == nil { resolved.genre = tracks.compactMap(\.genre).first }
        return AlbumDetail(album: resolved, tracks: tracks)
    }

    // MARK: Artists

    public func searchArtists(query: String, limit: Int = 20) async throws -> [Artist] {
        let items: [JamendoArtistDTO] = try await request("/artists/", [
            ("namesearch", query),
            ("order", "popularity_total"),
            ("limit", String(limit))
        ])
        return items.compactMap(Self.mapArtist)
    }

    public func artistDetail(id: String) async throws -> ArtistDetail {
        async let artistTask: [JamendoArtistDTO] = request("/artists/", [("id", id)])
        async let tracksTask: [JamendoArtistDTO] = request("/artists/tracks/", [
            ("id", id),
            ("order", "track_popularity_total"),
            ("audioformat", "mp32"),
            ("imagesize", "600"),
            ("limit", "1")
        ])
        async let albumsTask: [JamendoArtistDTO] = request("/artists/albums/", [
            ("id", id),
            ("imagesize", "600"),
            ("limit", "1")
        ])
        guard let artistDTO = try await artistTask.first, let artist = Self.mapArtist(artistDTO) else {
            throw KlangError.notFound
        }
        let trackDTOs = (try? await tracksTask.first?.tracks?.unwrapped()) ?? []
        let albumDTOs = (try? await albumsTask.first?.albums?.unwrapped()) ?? []
        var tracks = trackDTOs.compactMap { Self.mapTrack($0) }
        for index in tracks.indices where tracks[index].artistName == "Unbekannt" {
            tracks[index].artistName = artist.name
            tracks[index].artistID = artist.id
        }
        var albums = albumDTOs.compactMap(Self.mapAlbum)
        for index in albums.indices where albums[index].artistName == "Unbekannt" {
            albums[index].artistName = artist.name
            albums[index].artistID = artist.id
        }
        return ArtistDetail(
            artist: artist,
            topTracks: Array(tracks.prefix(20)),
            latestTracks: tracks.sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) },
            albums: albums,
            playlists: [],
            related: []
        )
    }

    // MARK: Playlists

    public func searchPlaylists(query: String, limit: Int = 20) async throws -> [Playlist] {
        let items: [JamendoPlaylistDTO] = try await request("/playlists/", [
            ("namesearch", query),
            ("limit", String(limit))
        ])
        return items.compactMap(Self.mapPlaylist)
    }

    public func playlistDetail(id: String) async throws -> PlaylistDetail {
        let items: [JamendoPlaylistDTO] = try await request("/playlists/tracks/", [
            ("id", id),
            ("audioformat", "mp32"),
            ("imagesize", "600")
        ])
        guard let dto = items.first, var playlist = Self.mapPlaylist(dto) else { throw KlangError.notFound }
        let tracks = (dto.tracks ?? []).unwrapped().compactMap { Self.mapTrack($0) }
        playlist.trackCount = tracks.count
        if playlist.artwork == nil { playlist.artwork = tracks.first?.artwork }
        return PlaylistDetail(playlist: playlist, tracks: tracks)
    }

    // MARK: - Mapping

    /// Jamendo-Albumcover in drei Größen.
    public static func albumArtwork(albumID: String, trackID: String? = nil) -> Artwork? {
        func url(_ width: Int) -> URL? {
            var string = "https://usercontent.jamendo.com?type=album&id=\(albumID)&width=\(width)"
            if let trackID { string += "&trackid=\(trackID)" }
            return URL(string: string)
        }
        return Artwork(small: url(200), medium: url(400), large: url(600))
    }

    /// Erzeugt aus einer Jamendo-Bild-URL drei Größen (Parameter `width`).
    static func artwork(from imageURL: String?) -> Artwork? {
        guard let imageURL, !imageURL.isEmpty, var components = URLComponents(string: imageURL) else { return nil }
        guard components.queryItems?.contains(where: { $0.name == "width" }) == true else {
            return Artwork(single: URL(string: imageURL))
        }
        func url(_ width: Int) -> URL? {
            components.queryItems = components.queryItems?.map { item in
                item.name == "width" ? URLQueryItem(name: "width", value: String(width)) : item
            }
            return components.url
        }
        return Artwork(small: url(200), medium: url(400), large: url(600))
    }

    static func mapTrack(_ dto: JamendoTrackDTO, album: Album? = nil) -> Track? {
        guard let name = dto.name?.nonEmpty, let audio = dto.audio.flatMap(URL.init(httpString:)) else { return nil }
        let genres = dto.musicinfo?.tags?.genres ?? []
        let genre = genres.first.map { raw -> String in
            if let match = Genre.matching(raw) { return match.audiusGenre ?? match.name }
            return raw.prefix(1).uppercased() + raw.dropFirst()
        } ?? album?.genre
        var extra: [String: String] = [:]
        if let instruments = dto.musicinfo?.tags?.instruments, !instruments.isEmpty {
            extra["Instrumente"] = instruments.prefix(5).joined(separator: ", ")
        }
        if let speed = dto.musicinfo?.speed, !speed.isEmpty { extra["Tempo"] = speed }
        if let vocal = dto.musicinfo?.vocalinstrumental, !vocal.isEmpty {
            extra["Gesang"] = vocal == "instrumental" ? "Instrumental" : "Mit Gesang"
        }
        let albumID = dto.albumId?.value.nonEmpty ?? album?.sourceID
        let artistID = dto.artistId?.value.nonEmpty ?? album?.artistID.map { $0.replacingOccurrences(of: "jamendo:", with: "") }
        let artwork = artwork(from: dto.image ?? dto.albumImage)
            ?? albumID.flatMap { albumArtwork(albumID: $0, trackID: dto.id.value) }
            ?? album?.artwork
        let allowed = dto.audiodownloadAllowed.map { ["true", "1"].contains($0.value.lowercased()) } ?? true
        return Track(
            source: .jamendo,
            sourceID: dto.id.value,
            title: name,
            artistName: dto.artistName?.nonEmpty ?? album?.artistName ?? "Unbekannt",
            artistID: artistID.map { Track.makeID(source: .jamendo, sourceID: $0) },
            albumTitle: dto.albumName?.nonEmpty ?? album?.title,
            albumID: albumID.map { Track.makeID(source: .jamendo, sourceID: $0) },
            duration: dto.duration?.value.map(Double.init),
            artwork: artwork,
            streamURL: audio,
            losslessStreamURL: LosslessAudio.jamendoFLACURL(for: audio),
            genre: genre,
            releaseDate: DateParser.parse(dto.releasedate) ?? album?.releaseDate,
            trackNumber: dto.position?.value,
            license: License.creativeCommons(fromURLString: dto.licenseCcurl),
            lyrics: dto.lyrics?.nonEmpty,
            permalink: dto.shareurl.flatMap(URL.init(httpString:)),
            isDownloadable: allowed,
            extraInfo: extra
        )
    }

    static func mapAlbum(_ dto: JamendoAlbumDTO) -> Album? {
        guard let name = dto.name?.nonEmpty else { return nil }
        let artistID = dto.artistId?.value.nonEmpty
        let trackCount = dto.tracks.map { $0.count }
        return Album(
            source: .jamendo,
            sourceID: dto.id.value,
            title: name,
            artistName: dto.artistName?.nonEmpty ?? "Unbekannt",
            artistID: artistID.map { Track.makeID(source: .jamendo, sourceID: $0) },
            artwork: artwork(from: dto.image) ?? albumArtwork(albumID: dto.id.value),
            releaseDate: DateParser.parse(dto.releasedate),
            trackCount: trackCount,
            license: nil,
            permalink: dto.shareurl.flatMap(URL.init(httpString:)),
            kind: (trackCount ?? 10) <= 2 ? .single : .album
        )
    }

    static func mapArtist(_ dto: JamendoArtistDTO) -> Artist? {
        guard let name = dto.name?.nonEmpty else { return nil }
        return Artist(
            source: .jamendo,
            sourceID: dto.id.value,
            name: name,
            artwork: dto.image.flatMap(URL.init(httpString:)).flatMap { Artwork(single: $0) },
            permalink: dto.shareurl.flatMap(URL.init(httpString:))
        )
    }

    static func mapPlaylist(_ dto: JamendoPlaylistDTO) -> Playlist? {
        guard let name = dto.name?.nonEmpty else { return nil }
        let tracks = (dto.tracks ?? []).unwrapped()
        return Playlist(
            source: .jamendo,
            sourceID: dto.id.value,
            title: name,
            curatorName: dto.userName?.nonEmpty ?? "Jamendo",
            artwork: tracks.first.flatMap { artwork(from: $0.image ?? $0.albumImage) },
            trackCount: dto.tracks == nil ? nil : tracks.count,
            updatedAt: DateParser.parse(dto.creationdate),
            permalink: dto.shareurl.flatMap(URL.init(httpString:))
        )
    }
}
