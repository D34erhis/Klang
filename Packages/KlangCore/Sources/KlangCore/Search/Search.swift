import Foundation

/// Kategorie-Filter der Suche.
public enum SearchCategory: String, CaseIterable, Sendable, Identifiable, Codable {
    case all
    case songs
    case artists
    case albums
    case playlists
    case stations

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "Alle"
        case .songs: return "Songs"
        case .artists: return "Künstler:innen"
        case .albums: return "Alben"
        case .playlists: return "Playlists"
        case .stations: return "Radio"
        }
    }
}

/// Sortierung der Suchergebnisse.
public enum SearchSortOrder: String, CaseIterable, Sendable, Identifiable, Codable {
    case relevance
    case popularity
    case title
    case newest
    case duration

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .relevance: return "Relevanz"
        case .popularity: return "Beliebtheit"
        case .title: return "Titel (A–Z)"
        case .newest: return "Neueste zuerst"
        case .duration: return "Dauer"
        }
    }

    public var symbolName: String {
        switch self {
        case .relevance: return "sparkle.magnifyingglass"
        case .popularity: return "flame"
        case .title: return "textformat"
        case .newest: return "calendar"
        case .duration: return "clock"
        }
    }
}

/// Filter- und Sortieroptionen der Suche.
public struct SearchOptions: Hashable, Sendable, Codable {
    public var sources: Set<MusicSource>
    public var category: SearchCategory
    public var sort: SearchSortOrder

    public init(
        sources: Set<MusicSource> = [.audius, .openverse, .jamendo, .internetArchive, .radioBrowser],
        category: SearchCategory = .all,
        sort: SearchSortOrder = .relevance
    ) {
        self.sources = sources
        self.category = category
        self.sort = sort
    }

    public func includes(_ category: SearchCategory) -> Bool {
        self.category == .all || self.category == category
    }
}

/// Ergebnisse einer Suche über alle Quellen.
public struct SearchResults: Hashable, Sendable {
    public var query: String
    public var topResult: MusicItem?
    public var tracks: [Track]
    public var artists: [Artist]
    public var albums: [Album]
    public var playlists: [Playlist]
    public var stations: [RadioStation]
    public var genres: [Genre]
    public var failedSources: [MusicSource]

    public init(
        query: String,
        topResult: MusicItem? = nil,
        tracks: [Track] = [],
        artists: [Artist] = [],
        albums: [Album] = [],
        playlists: [Playlist] = [],
        stations: [RadioStation] = [],
        genres: [Genre] = [],
        failedSources: [MusicSource] = []
    ) {
        self.query = query
        self.topResult = topResult
        self.tracks = tracks
        self.artists = artists
        self.albums = albums
        self.playlists = playlists
        self.stations = stations
        self.genres = genres
        self.failedSources = failedSources
    }

    public var isEmpty: Bool {
        tracks.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty && stations.isEmpty && genres.isEmpty
    }

    public var totalCount: Int {
        tracks.count + artists.count + albums.count + playlists.count + stations.count + genres.count
    }
}

/// Vorschlag während der Eingabe.
public struct SearchSuggestion: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable, Hashable {
        case recent
        case query
        case item
        case genre
    }

    public var id: String
    public var text: String
    public var kind: Kind
    public var item: MusicItem?

    public init(text: String, kind: Kind, item: MusicItem? = nil) {
        self.text = text
        self.kind = kind
        self.item = item
        self.id = "\(kind.rawValue)|\(item?.id ?? text.lowercased())"
    }
}

/// Bewertet und sortiert Suchergebnisse quellübergreifend.
public enum SearchRanker {
    /// Beliebtheit 0…1 (logarithmisch).
    public static func popularity(_ count: Int?) -> Double {
        guard let count, count > 0 else { return 0 }
        return min(log10(Double(count) + 1) / 7, 1)
    }

    /// Offizieller Katalog (Apple Music) leicht bevorzugen: dort gibt es keine Abrufzahlen,
    /// und Treffer zu bekannten Künstler:innen sollen nicht hinter Fan-Uploads landen.
    public static func sourceBoost(_ source: MusicSource) -> Double {
        source == .appleMusic ? 0.12 : 0
    }

    public static func score(_ track: Track, query: String) -> Double {
        let title = TextSimilarity.relevance(query: query, candidate: track.title.normalizedForSearch)
        let artist = TextSimilarity.relevance(query: query, candidate: track.artistName.normalizedForSearch)
        let combined = TextSimilarity.relevance(query: query, candidate: "\(track.artistName) \(track.title)".normalizedForSearch)
        let album = TextSimilarity.relevance(query: query, candidate: (track.albumTitle ?? "").normalizedForSearch)
        let text = max(title, artist * 0.92, combined * 0.95, album * 0.6)
        return text * 0.78 + popularity(track.playCount) * 0.22 + sourceBoost(track.source)
    }

    public static func score(_ artist: Artist, query: String) -> Double {
        let text = max(
            TextSimilarity.relevance(query: query, candidate: artist.name.normalizedForSearch),
            TextSimilarity.relevance(query: query, candidate: (artist.handle ?? "").normalizedForSearch) * 0.9
        )
        let verifiedBoost = artist.isVerified ? 0.05 : 0
        return text * 0.75 + popularity(artist.followerCount.map { $0 * 20 }) * 0.2 + verifiedBoost + sourceBoost(artist.source)
    }

    public static func score(_ album: Album, query: String) -> Double {
        let text = max(
            TextSimilarity.relevance(query: query, candidate: album.title.normalizedForSearch),
            TextSimilarity.relevance(query: query, candidate: album.artistName.normalizedForSearch) * 0.85
        )
        return text * 0.8 + popularity(album.playCount) * 0.2 + sourceBoost(album.source)
    }

    public static func score(_ playlist: Playlist, query: String) -> Double {
        let text = TextSimilarity.relevance(query: query, candidate: playlist.title.normalizedForSearch)
        return text * 0.8 + popularity(playlist.playCount) * 0.2
    }

    public static func score(_ station: RadioStation, query: String) -> Double {
        let name = TextSimilarity.relevance(query: query, candidate: station.name.normalizedForSearch)
        let tags = TextSimilarity.relevance(query: query, candidate: station.tags.joined(separator: " ").normalizedForSearch) * 0.6
        return max(name, tags) * 0.8 + popularity(station.clickCount.map { $0 * 100 }) * 0.2
    }

    // MARK: Sortierung

    public static func sortTracks(_ tracks: [Track], query: String, order: SearchSortOrder) -> [Track] {
        let q = query.normalizedForSearch
        let unique = tracks.uniqued(by: \.deduplicationKey)
        switch order {
        case .relevance:
            return unique
                .map { ($0, score($0, query: q)) }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        case .popularity:
            return unique.sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }
        case .title:
            return unique.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .newest:
            return unique.sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
        case .duration:
            return unique.sorted { ($0.duration ?? 0) < ($1.duration ?? 0) }
        }
    }

    public static func sortArtists(_ artists: [Artist], query: String, order: SearchSortOrder) -> [Artist] {
        let q = query.normalizedForSearch
        let unique = artists.uniqued(by: { $0.name.normalizedForSearch + "|" + $0.source.rawValue })
        switch order {
        case .popularity:
            return unique.sorted { ($0.followerCount ?? 0) > ($1.followerCount ?? 0) }
        case .title:
            return unique.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default:
            return unique.map { ($0, score($0, query: q)) }.sorted { $0.1 > $1.1 }.map(\.0)
        }
    }

    public static func sortAlbums(_ albums: [Album], query: String, order: SearchSortOrder) -> [Album] {
        let q = query.normalizedForSearch
        let unique = albums.uniqued(by: \.id)
        switch order {
        case .popularity:
            return unique.sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }
        case .title:
            return unique.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .newest:
            return unique.sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
        default:
            return unique.map { ($0, score($0, query: q)) }.sorted { $0.1 > $1.1 }.map(\.0)
        }
    }

    public static func sortPlaylists(_ playlists: [Playlist], query: String, order: SearchSortOrder) -> [Playlist] {
        let q = query.normalizedForSearch
        let unique = playlists.uniqued(by: \.id)
        switch order {
        case .popularity:
            return unique.sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }
        case .title:
            return unique.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .newest:
            return unique.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        default:
            return unique.map { ($0, score($0, query: q)) }.sorted { $0.1 > $1.1 }.map(\.0)
        }
    }

    public static func sortStations(_ stations: [RadioStation], query: String, order: SearchSortOrder) -> [RadioStation] {
        let q = query.normalizedForSearch
        switch order {
        case .popularity:
            return stations.sorted { ($0.clickCount ?? 0) > ($1.clickCount ?? 0) }
        case .title:
            return stations.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default:
            return stations.map { ($0, score($0, query: q)) }.sorted { $0.1 > $1.1 }.map(\.0)
        }
    }

    /// Wählt das „Top-Ergebnis“ wie bei Apple Music: passende:r Künstler:in vor Song vor Album/Playlist.
    public static func topResult(
        query: String,
        tracks: [Track],
        artists: [Artist],
        albums: [Album],
        playlists: [Playlist],
        stations: [RadioStation]
    ) -> MusicItem? {
        let q = query.normalizedForSearch
        guard !q.isEmpty else { return nil }
        var candidates: [(MusicItem, Double)] = []
        if let artist = artists.first {
            let nameMatch = TextSimilarity.relevance(query: q, candidate: artist.name.normalizedForSearch)
            candidates.append((.artist(artist), nameMatch >= 0.9 ? score(artist, query: q) + 0.25 : score(artist, query: q)))
        }
        if let track = tracks.first {
            candidates.append((.track(track), score(track, query: q) + 0.05))
        }
        if let album = albums.first {
            candidates.append((.album(album), score(album, query: q)))
        }
        if let playlist = playlists.first {
            candidates.append((.playlist(playlist), score(playlist, query: q) - 0.05))
        }
        if let station = stations.first {
            candidates.append((.station(station), score(station, query: q) - 0.05))
        }
        return candidates.max { $0.1 < $1.1 }?.0
    }

    /// Genres, die zur Suchanfrage passen.
    public static func matchingGenres(_ query: String) -> [Genre] {
        let q = query.normalizedForSearch
        guard q.count >= 2 else { return [] }
        return Genre.all.filter {
            $0.name.normalizedForSearch.hasPrefix(q)
                || ($0.audiusGenre ?? "").normalizedForSearch.hasPrefix(q)
                || q.hasPrefix($0.name.normalizedForSearch)
        }
    }
}
