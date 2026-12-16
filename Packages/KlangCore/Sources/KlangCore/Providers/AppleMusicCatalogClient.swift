import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - DTOs

struct ITunesResponseDTO: Decodable {
    let resultCount: FlexibleInt?
    let results: [Lossy<ITunesItemDTO>]?
}

/// Ein Eintrag der iTunes-Such- bzw. Lookup-API (Künstler:in, Album oder Song).
struct ITunesItemDTO: Decodable {
    let wrapperType: String?
    let kind: String?
    let collectionType: String?
    let artistId: FlexibleInt?
    let collectionId: FlexibleInt?
    let trackId: FlexibleInt?
    let artistName: String?
    let collectionName: String?
    let trackName: String?
    let artistViewUrl: String?
    let artistLinkUrl: String?
    let collectionViewUrl: String?
    let trackViewUrl: String?
    let artworkUrl100: String?
    let artworkUrl60: String?
    let collectionExplicitness: String?
    let trackExplicitness: String?
    let trackCount: FlexibleInt?
    let trackNumber: FlexibleInt?
    let discNumber: FlexibleInt?
    let discCount: FlexibleInt?
    let trackTimeMillis: FlexibleInt?
    let releaseDate: String?
    let primaryGenreName: String?
    let copyright: String?
    let isStreamable: Bool?
}

// MARK: - Anfrage-Budget

/// Begrenzt die Zahl der Anfragen in einem gleitenden Zeitfenster.
/// Die iTunes-API erlaubt nur etwa 20 Abfragen pro Minute; darüber sperrt sie kurzzeitig.
public actor RequestBudget {
    private let limit: Int
    private let window: TimeInterval
    private var stamps: [Date] = []

    public init(limit: Int, window: TimeInterval) {
        self.limit = max(limit, 1)
        self.window = window
    }

    /// Belegt einen Platz. Wartet höchstens `maxWait` Sekunden, sonst `KlangError.rateLimited`.
    public func take(maxWait: TimeInterval) async throws {
        while true {
            let now = Date()
            stamps.removeAll { now.timeIntervalSince($0) >= window }
            if stamps.count < limit {
                stamps.append(now)
                return
            }
            let wait = window - now.timeIntervalSince(stamps[0]) + 0.05
            guard wait <= maxWait else { throw KlangError.rateLimited }
            try await Task.sleep(nanoseconds: UInt64(max(wait, 0.01) * 1_000_000_000))
        }
    }

    /// Freie Plätze im aktuellen Fenster.
    public func remaining(now: Date = Date()) -> Int {
        stamps.removeAll { now.timeIntervalSince($0) >= window }
        return max(limit - stamps.count, 0)
    }
}

// MARK: - Client

/// Katalog von Apple Music über die öffentliche iTunes-Such-API (ohne Schlüssel).
///
/// Liefert nur Metadaten und Cover. Abgespielt werden die Titel ausschließlich über das
/// Apple-Music-Abo der Nutzerin bzw. des Nutzers (Musik-App von Apple) – die App lädt,
/// speichert oder streamt die Audiodaten nicht selbst.
public final class AppleMusicCatalogClient: Sendable {
    public static let baseURL = "https://itunes.apple.com"

    private let http: HTTPClient
    private let storefrontProvider: @Sendable () -> String?
    private let budget: RequestBudget

    /// - Parameter storefront: Ländercode des Apple-Music-Kontos (z. B. „de“); bestimmt, welche Titel verfügbar sind.
    public init(
        http: HTTPClient = HTTPClient(),
        budget: RequestBudget = RequestBudget(limit: 20, window: 60),
        storefront: @escaping @Sendable () -> String? = { nil }
    ) {
        self.http = http
        self.budget = budget
        self.storefrontProvider = storefront
    }

    /// Zweistelliger Ländercode für die Anfragen (Standard: Deutschland).
    public var country: String {
        Self.normalizedCountry(storefrontProvider())
    }

    static func normalizedCountry(_ raw: String?) -> String {
        let code = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard code.count == 2, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return "de" }
        return code
    }

    /// Wie lange eine Anfrage auf einen freien Platz im Budget warten darf.
    public enum Urgency: Sendable {
        /// Suche während des Tippens: lieber auslassen als warten.
        case background
        /// Vom Nutzer geöffnete Seite: kurz warten.
        case interactive

        var maxWait: TimeInterval {
            switch self {
            case .background: return 0
            case .interactive: return 20
            }
        }
    }

    private func request(_ path: String, _ query: [(String, String?)], urgency: Urgency) async throws -> [ITunesItemDTO] {
        try await budget.take(maxWait: urgency.maxWait)
        let url = try URL.build(Self.baseURL, path: path, query: query + [("country", country)])
        do {
            let response = try await http.decode(ITunesResponseDTO.self, from: url)
            return (response.results ?? []).unwrapped()
        } catch let error as KlangError {
            // Die API antwortet auf zu viele Anfragen mit 403.
            if case .http(let status) = error, status == 403 {
                throw KlangError.rateLimited
            }
            throw error
        }
    }

    // MARK: Suche

    public func searchSongs(query: String, limit: Int = 25, urgency: Urgency = .background) async throws -> [Track] {
        let items = try await request("/search", [
            ("term", query), ("media", "music"), ("entity", "song"), ("limit", String(limit))
        ], urgency: urgency)
        return items.compactMap { Self.mapTrack($0) }.uniqued(by: \.id)
    }

    public func searchAlbums(query: String, limit: Int = 15, urgency: Urgency = .background) async throws -> [Album] {
        let items = try await request("/search", [
            ("term", query), ("media", "music"), ("entity", "album"), ("limit", String(limit))
        ], urgency: urgency)
        return Self.deduplicatedAlbums(items.compactMap { Self.mapAlbumCandidate($0) })
    }

    public func searchArtists(query: String, limit: Int = 10, urgency: Urgency = .background) async throws -> [Artist] {
        let items = try await request("/search", [
            ("term", query), ("media", "music"), ("entity", "musicArtist"), ("limit", String(limit))
        ], urgency: urgency)
        return items.compactMap(Self.mapArtist).uniqued(by: \.id)
    }

    // MARK: Detailseiten

    /// Album mit allen bei Apple Music streambaren Titeln.
    public func albumDetail(id: String) async throws -> AlbumDetail {
        let items = try await request("/lookup", [("id", id), ("entity", "song"), ("limit", "200")], urgency: .interactive)
        let details = Self.albumDetails(from: items)
        guard let detail = details.first(where: { $0.album.sourceID == id }) ?? details.first else {
            throw KlangError.notFound
        }
        return detail
    }

    /// Mehrere Alben mit ihren Titeln: eine Anfrage je 20 Alben statt einer pro Album.
    /// Die Reihenfolge folgt `ids`; nicht gefundene Alben fehlen im Ergebnis.
    public func albumDetails(ids: [String], urgency: Urgency = .interactive) async throws -> [AlbumDetail] {
        let unique = ids.uniqued(by: { $0 })
        var details: [AlbumDetail] = []
        var start = 0
        while start < unique.count {
            let chunk = unique[start..<min(start + Self.lookupBatchSize, unique.count)]
            let items = try await request("/lookup", [
                ("id", chunk.joined(separator: ",")), ("entity", "song"), ("limit", "200")
            ], urgency: urgency)
            details += Self.albumDetails(from: items)
            start += Self.lookupBatchSize
        }
        let order = Dictionary(unique.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return details
            .uniqued(by: \.album.id)
            .sorted { (order[$0.album.sourceID] ?? .max) < (order[$1.album.sourceID] ?? .max) }
    }

    /// Höchstens so viele IDs pro Lookup-Anfrage.
    static let lookupBatchSize = 20

    /// Alben, Singles und EPs einer Künstlerin/eines Künstlers (ohne Gastauftritte und Doppelungen).
    public func artistAlbums(id: String, name: String? = nil, urgency: Urgency = .interactive) async throws -> [Album] {
        let items = try await request("/lookup", [("id", id), ("entity", "album"), ("limit", "200")], urgency: urgency)
        let artistName = name ?? items.first(where: { $0.wrapperType == "artist" })?.artistName ?? ""
        return Self.discography(from: items, artistID: id, artistName: artistName)
    }

    /// Beliebteste Songs einer Künstlerin/eines Künstlers.
    public func artistTopSongs(id: String, limit: Int = 20, urgency: Urgency = .interactive) async throws -> [Track] {
        let items = try await request("/lookup", [("id", id), ("entity", "song"), ("limit", String(limit))], urgency: urgency)
        return items.compactMap { Self.mapTrack($0) }.uniqued(by: \.deduplicationKey)
    }

    public func artistDetail(id: String, fallback: Artist? = nil) async throws -> ArtistDetail {
        async let albumsTask = request("/lookup", [("id", id), ("entity", "album"), ("limit", "200")], urgency: .interactive)
        async let songsTask = request("/lookup", [("id", id), ("entity", "song"), ("limit", "25")], urgency: .interactive)
        let albumItems = try await albumsTask
        let songItems = (try? await songsTask) ?? []

        let artistDTO = albumItems.first(where: { $0.wrapperType == "artist" }) ?? songItems.first(where: { $0.wrapperType == "artist" })
        guard var artist = artistDTO.flatMap(Self.mapArtist) ?? fallback else { throw KlangError.notFound }
        let albums = Self.discography(from: albumItems, artistID: id, artistName: artist.name)
        let songs = songItems.compactMap { Self.mapTrack($0) }.uniqued(by: \.deduplicationKey)
        if artist.artwork == nil {
            artist.artwork = Self.representativeArtwork(albums: albums, tracks: songs)
        }
        let latest = albums
            .sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
            .first
        var latestTracks: [Track] = []
        if let latest {
            // „Neueste Veröffentlichung“: ein Titel des neuesten Albums aus den Top-Songs, sonst keiner.
            latestTracks = songs.filter { $0.albumID == latest.id }
        }
        return ArtistDetail(
            artist: artist,
            topTracks: songs,
            latestTracks: latestTracks,
            albums: albums,
            playlists: [],
            related: []
        )
    }

    /// Mehrere Alben auf einmal (Lookup mit Komma-getrennten IDs).
    public func albums(ids: [String], urgency: Urgency = .interactive) async throws -> [Album] {
        guard !ids.isEmpty else { return [] }
        let items = try await request("/lookup", [("id", ids.joined(separator: ","))], urgency: urgency)
        return items.compactMap { Self.mapAlbumCandidate($0)?.album }
    }

    // MARK: - Abbildung

    /// Schlüssel in `Track.extraInfo` für die CD-Nummer (sortiert mehrteilige Alben).
    public static let discKey = "CD"

    /// Alben samt Titeln aus einer Lookup-Antwort (auch mit mehreren Alben), Titel nach CD und Nummer sortiert.
    static func albumDetails(from items: [ITunesItemDTO]) -> [AlbumDetail] {
        var details: [AlbumDetail] = []
        var indexByID: [String: Int] = [:]
        for dto in items where dto.wrapperType == "collection" {
            guard let album = mapAlbumCandidate(dto)?.album, indexByID[album.sourceID] == nil else { continue }
            indexByID[album.sourceID] = details.count
            details.append(AlbumDetail(album: album, tracks: []))
        }
        for dto in items where dto.wrapperType == "track" {
            guard let collectionID = appleID(dto.collectionId), let index = indexByID[collectionID],
                  let track = mapTrack(dto, fallbackAlbum: details[index].album)
            else { continue }
            details[index].tracks.append(track)
        }
        for index in details.indices {
            details[index].tracks = details[index].tracks
                .uniqued(by: \.id)
                .sorted { lhs, rhs in
                    let leftDisc = Int(lhs.extraInfo[discKey] ?? "") ?? 1
                    let rightDisc = Int(rhs.extraInfo[discKey] ?? "") ?? 1
                    if leftDisc != rightDisc { return leftDisc < rightDisc }
                    return (lhs.trackNumber ?? 0) < (rhs.trackNumber ?? 0)
                }
            if !details[index].tracks.isEmpty {
                details[index].album.trackCount = details[index].tracks.count
            }
        }
        return details
    }

    static func appleID(_ value: FlexibleInt?) -> String? {
        guard let raw = value?.value, raw > 0 else { return nil }
        return String(raw)
    }

    /// Cover in mehreren Größen aus `…/100x100bb.jpg`.
    static func artwork(from raw: String?) -> Artwork? {
        guard let raw, let base = URL(httpString: raw)?.upgradedToHTTPS.absoluteString else { return nil }
        guard let slash = base.lastIndex(of: "/") else { return Artwork(single: URL(string: base)) }
        let prefix = base[..<slash]
        let last = base[base.index(after: slash)...]
        let isSized = last.contains("x") && (last.hasSuffix("bb.jpg") || last.hasSuffix("bb.png"))
        guard isSized else { return Artwork(single: URL(string: base)) }
        let ext = last.hasSuffix(".png") ? "png" : "jpg"
        func sized(_ pixels: Int) -> URL? { URL(string: "\(prefix)/\(pixels)x\(pixels)bb.\(ext)") }
        return Artwork(small: sized(200), medium: sized(600), large: sized(1200))
    }

    /// Entfernt Tracking-Parameter (`uo=4`) aus Apple-Music-Links.
    static func cleanLink(_ raw: String?) -> URL? {
        guard let raw, var components = URLComponents(string: raw) else { return nil }
        components.queryItems = components.queryItems?.filter { $0.name != "uo" }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.url.flatMap { URL(httpString: $0.absoluteString) }
    }

    static func mapArtist(_ dto: ITunesItemDTO) -> Artist? {
        guard dto.wrapperType == "artist", let id = appleID(dto.artistId),
              let name = dto.artistName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
        else { return nil }
        return Artist(
            source: .appleMusic,
            sourceID: id,
            name: name,
            permalink: cleanLink(dto.artistLinkUrl ?? dto.artistViewUrl)
        )
    }

    /// Album plus Angaben, die nur zum Aussortieren gebraucht werden.
    struct AlbumCandidate {
        var album: Album
        var explicitness: String
        /// Titel ohne Zusätze in Klammern – erkennt Clean/Explicit-Doppelungen.
        var baseKey: String
        var isDeluxe: Bool
        var isFeature: Bool
        var artistRawID: String?
    }

    static func mapAlbumCandidate(_ dto: ITunesItemDTO) -> AlbumCandidate? {
        guard dto.wrapperType == "collection", let id = appleID(dto.collectionId),
              let rawTitle = dto.collectionName?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty
        else { return nil }
        let (title, kind) = classify(title: rawTitle, collectionType: dto.collectionType, trackCount: dto.trackCount?.value)
        let artistID = appleID(dto.artistId)
        let album = Album(
            source: .appleMusic,
            sourceID: id,
            title: title,
            artistName: dto.artistName ?? "Unbekannt",
            artistID: artistID.map { Track.makeID(source: .appleMusic, sourceID: $0) },
            artwork: artwork(from: dto.artworkUrl100 ?? dto.artworkUrl60),
            releaseDate: DateParser.parse(dto.releaseDate),
            genre: dto.primaryGenreName,
            trackCount: dto.trackCount?.value,
            notes: dto.copyright,
            permalink: cleanLink(dto.collectionViewUrl),
            kind: kind
        )
        let lowered = rawTitle.lowercased()
        return AlbumCandidate(
            album: album,
            explicitness: dto.collectionExplicitness ?? "",
            baseKey: baseKey(for: title),
            isDeluxe: lowered.contains("deluxe"),
            isFeature: lowered.contains("(feat.") || lowered.contains("[feat.") || lowered.contains("feat. "),
            artistRawID: artistID
        )
    }

    /// Entfernt „ - Single“/„ - EP“ und bestimmt die Art der Veröffentlichung.
    static func classify(title rawTitle: String, collectionType: String?, trackCount: Int?) -> (String, AlbumKind) {
        var title = rawTitle
        var kind: AlbumKind = .album
        if title.hasSuffix(" - Single") {
            title = String(title.dropLast(" - Single".count))
            kind = .single
        } else if title.hasSuffix(" - EP") {
            title = String(title.dropLast(" - EP".count))
            kind = .ep
        }
        let lowered = title.lowercased()
        if kind == .album {
            if collectionType?.lowercased() == "compilation" {
                kind = .compilation
            } else if lowered.contains("live at ") || lowered.contains("live from ") || lowered.contains("(live")
                        || lowered.contains("[live") || lowered.hasSuffix(" live") {
                kind = .live
            } else if let trackCount, trackCount <= 3 {
                kind = .single
            }
        }
        return (title, kind)
    }

    /// Vergleichsschlüssel: Kleinschreibung, ohne Klammerzusätze, Deluxe-Fassungen getrennt.
    static func baseKey(for title: String) -> String {
        var result = ""
        var depth = 0
        for character in title {
            if character == "(" || character == "[" {
                depth += 1
            } else if character == ")" || character == "]" {
                depth = max(depth - 1, 0)
            } else if depth == 0 {
                result.append(character)
            }
        }
        var key = result.lowercased()
        if let range = key.range(of: " - deluxe") {
            key = String(key[..<range.lowerBound])
        }
        let normalized = key.normalizedForSearch
        return title.lowercased().contains("deluxe") ? normalized + "|deluxe" : normalized
    }

    /// Rangfolge bei Doppelungen: Explicit (Original) vor ungekennzeichnet vor Clean.
    static func explicitnessRank(_ value: String) -> Int {
        switch value {
        case "explicit": return 0
        case "notExplicit": return 1
        default: return 2
        }
    }

    static func deduplicatedAlbums(_ candidates: [AlbumCandidate]) -> [Album] {
        var best: [String: AlbumCandidate] = [:]
        var order: [String] = []
        for candidate in candidates {
            let key = "\(candidate.album.artistName.normalizedForSearch)|\(candidate.baseKey)|\(candidate.album.kind.rawValue)"
            if let existing = best[key] {
                if isPreferred(candidate, over: existing) { best[key] = candidate }
            } else {
                best[key] = candidate
                order.append(key)
            }
        }
        return order.compactMap { best[$0]?.album }
    }

    static func isPreferred(_ candidate: AlbumCandidate, over existing: AlbumCandidate) -> Bool {
        let newRank = explicitnessRank(candidate.explicitness)
        let oldRank = explicitnessRank(existing.explicitness)
        if newRank != oldRank { return newRank < oldRank }
        let newCount = candidate.album.trackCount ?? 0
        let oldCount = existing.album.trackCount ?? 0
        if newCount != oldCount { return newCount > oldCount }
        return (candidate.album.releaseDate ?? .distantFuture) < (existing.album.releaseDate ?? .distantFuture)
    }

    /// Diskografie aus einem Künstler-Lookup: eigene Veröffentlichungen und gemeinsame Alben
    /// (Name enthält die Künstlerin/den Künstler), ohne Gastauftritte, Clean-Doppelungen und Vorab-Fassungen.
    static func discography(from items: [ITunesItemDTO], artistID: String, artistName: String) -> [Album] {
        let wantedWords = artistName.searchTokens
        let candidates = items.compactMap(mapAlbumCandidate).filter { candidate in
            let ownRelease = candidate.artistRawID == artistID
            // Ganze Wörter vergleichen: „Ye“ darf nicht auf „Kanye West“ passen.
            let sharedRelease = containsWordSequence(candidate.album.artistName.searchTokens, wantedWords)
            guard ownRelease || sharedRelease else { return false }
            if candidate.isFeature && !ownRelease { return false }
            return true
        }
        // Gekürzte Vorab-Fassungen (z. B. 4 von 18 Titeln) fallen beim Zusammenführen weg,
        // weil die vollständige Fassung mehr Titel hat.
        return deduplicatedAlbums(candidates)
            .sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
    }

    /// Enthält `words` die Wortfolge `wanted` (z. B. „kanye west“ in „jay z kanye west“)?
    static func containsWordSequence(_ words: [String], _ wanted: [String]) -> Bool {
        guard !wanted.isEmpty, words.count >= wanted.count else { return false }
        for start in 0...(words.count - wanted.count) where Array(words[start..<(start + wanted.count)]) == wanted {
            return true
        }
        return false
    }

    static func mapTrack(_ dto: ITunesItemDTO, fallbackAlbum: Album? = nil) -> Track? {
        guard dto.wrapperType == "track", dto.kind == "song", let id = appleID(dto.trackId),
              let title = dto.trackName?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
        else { return nil }
        // Nur bei Apple Music streambare Titel (manche Bonustitel gibt es nur zum Kauf).
        if dto.isStreamable == false { return nil }
        let artistID = appleID(dto.artistId)
        let albumID = appleID(dto.collectionId)
        let albumTitle = dto.collectionName.map { classify(title: $0, collectionType: nil, trackCount: nil).0 }
        var extra: [String: String] = [:]
        if let disc = dto.discNumber?.value, let count = dto.discCount?.value, count > 1 {
            extra[discKey] = String(disc)
        }
        return Track(
            source: .appleMusic,
            sourceID: id,
            title: title,
            artistName: dto.artistName ?? fallbackAlbum?.artistName ?? "Unbekannt",
            artistID: artistID.map { Track.makeID(source: .appleMusic, sourceID: $0) } ?? fallbackAlbum?.artistID,
            albumTitle: albumTitle ?? fallbackAlbum?.title,
            albumID: albumID.map { Track.makeID(source: .appleMusic, sourceID: $0) } ?? fallbackAlbum?.id,
            duration: dto.trackTimeMillis?.value.map { TimeInterval($0) / 1000 },
            artwork: artwork(from: dto.artworkUrl100 ?? dto.artworkUrl60) ?? fallbackAlbum?.artwork,
            genre: dto.primaryGenreName,
            releaseDate: DateParser.parse(dto.releaseDate),
            trackNumber: dto.trackNumber?.value,
            permalink: cleanLink(dto.trackViewUrl),
            isDownloadable: false,
            isExplicit: dto.trackExplicitness == "explicit",
            extraInfo: extra
        )
    }

    /// Studioalben ohne doppelte Deluxe-Fassungen – für eine aufgeräumte Mediathek.
    /// Eine Deluxe-Fassung bleibt nur, wenn es keine normale Fassung gibt.
    public static func standardEditions(_ albums: [Album]) -> [Album] {
        let full = albums.filter { $0.kind == .album }
        func isDeluxe(_ album: Album) -> Bool { album.title.lowercased().contains("deluxe") }
        func key(_ album: Album) -> String {
            "\(album.artistName.normalizedForSearch)|" + baseKey(for: album.title).replacingOccurrences(of: "|deluxe", with: "")
        }
        let standardKeys = Set(full.filter { !isDeluxe($0) }.map(key))
        return full
            .filter { !isDeluxe($0) || !standardKeys.contains(key($0)) }
            .uniqued(by: key)
    }

    /// Bild für Künstler:innen (die API liefert keine Fotos): Cover des neuesten Albums.
    static func representativeArtwork(albums: [Album], tracks: [Track]) -> Artwork? {
        let fullAlbums = albums.filter { $0.kind == .album }
        let newest = (fullAlbums.isEmpty ? albums : fullAlbums)
            .sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
            .first
        return newest?.artwork ?? tracks.first?.artwork
    }

    /// Ergänzt Künstlerbilder aus gefundenen Alben und Songs (gleiche Künstler-ID).
    public static func attachingArtwork(to artists: [Artist], albums: [Album], tracks: [Track]) -> [Artist] {
        artists.map { artist in
            guard artist.source == .appleMusic, artist.artwork == nil else { return artist }
            var copy = artist
            let ownAlbums = albums.filter { $0.artistID == artist.id }
            let ownTracks = tracks.filter { $0.artistID == artist.id }
            copy.artwork = representativeArtwork(albums: ownAlbums, tracks: ownTracks)
            return copy
        }
    }
}
