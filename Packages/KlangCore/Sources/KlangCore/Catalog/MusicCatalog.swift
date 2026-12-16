import Foundation

/// Startpunkt eines endlosen Senders („Sender erstellen“).
public enum StationSeed: Hashable, Sendable, Codable {
    case genre(Genre)
    case mood(Mood)
    case track(Track)
    case artist(Artist)
    case trending

    public var title: String {
        switch self {
        case .genre(let genre): return "\(genre.name) Station"
        case .mood(let mood): return "\(mood.name) Station"
        case .track(let track): return "Station: \(track.title)"
        case .artist(let artist): return "\(artist.name) Station"
        case .trending: return "Music Hits Station"
        }
    }

    public var subtitle: String {
        switch self {
        case .genre: return "Endlos-Sender mit angesagter Musik"
        case .mood: return "Musik für deine Stimmung"
        case .track(let track): return "Inspiriert von \(track.artistName)"
        case .artist: return "Mit ähnlichen Künstler:innen"
        case .trending: return "Die Hits der Woche, endlos"
        }
    }
}

/// Bündelt alle Musikquellen: Suche, Detailseiten, Feeds und Sender.
public final class MusicCatalog: Sendable {
    public let audius: AudiusClient
    public let archive: InternetArchiveClient
    public let openverse: OpenverseClient
    public let jamendo: JamendoClient
    public let radio: RadioBrowserClient
    /// Apple-Music-Katalog (nur Metadaten; Wiedergabe über das eigene Abo).
    public let appleMusic: AppleMusicCatalogClient

    private let trackCache = ExpiringCache<String, [Track]>(lifetime: 10 * 60)
    private let albumCache = ExpiringCache<String, [Album]>(lifetime: 30 * 60)
    private let playlistCache = ExpiringCache<String, [Playlist]>(lifetime: 15 * 60)
    private let stationCache = ExpiringCache<String, [RadioStation]>(lifetime: 30 * 60)
    private let albumDetailCache = ExpiringCache<String, AlbumDetail>(lifetime: 30 * 60, maxEntries: 60)
    private let playlistDetailCache = ExpiringCache<String, PlaylistDetail>(lifetime: 10 * 60, maxEntries: 60)
    private let artistDetailCache = ExpiringCache<String, ArtistDetail>(lifetime: 15 * 60, maxEntries: 60)
    private let genreCache = ExpiringCache<String, GenreContent>(lifetime: 15 * 60, maxEntries: 40)
    /// Apple-Music-Suchergebnisse: die iTunes-API erlaubt nur wenige Abfragen pro Minute.
    private let appleSearchCache = ExpiringCache<String, AppleSearchResult>(lifetime: 15 * 60, maxEntries: 80)
    private let appleAlbumListCache = ExpiringCache<String, [Album]>(lifetime: 60 * 60, maxEntries: 40)

    private struct AppleSearchResult: Sendable {
        var tracks: [Track] = []
        var albums: [Album] = []
        var artists: [Artist] = []
    }

    public init(
        http: HTTPClient = HTTPClient(),
        jamendoClientID: @escaping @Sendable () -> String? = { nil },
        appleMusicStorefront: @escaping @Sendable () -> String? = { nil }
    ) {
        audius = AudiusClient(http: http)
        archive = InternetArchiveClient(http: http)
        openverse = OpenverseClient(http: http)
        jamendo = JamendoClient(http: http, clientIDProvider: jamendoClientID)
        radio = RadioBrowserClient(http: http)
        appleMusic = AppleMusicCatalogClient(http: http, storefront: appleMusicStorefront)
    }

    public var isJamendoConfigured: Bool { jamendo.isConfigured }

    public func clearCaches() async {
        await trackCache.removeAll()
        await albumCache.removeAll()
        await playlistCache.removeAll()
        await stationCache.removeAll()
        await albumDetailCache.removeAll()
        await playlistDetailCache.removeAll()
        await artistDetailCache.removeAll()
        await genreCache.removeAll()
        await appleSearchCache.removeAll()
        await appleAlbumListCache.removeAll()
    }

    /// Zerlegt eine globale ID („audius:abc“) in Quelle und Quell-ID.
    public static func parseID(_ id: String) -> (source: MusicSource, sourceID: String)? {
        guard let separator = id.firstIndex(of: ":") else { return nil }
        let rawSource = String(id[..<separator])
        let sourceID = String(id[id.index(after: separator)...])
        guard let source = MusicSource(rawValue: rawSource), !sourceID.isEmpty else { return nil }
        return (source, sourceID)
    }

    // MARK: - Suche

    private struct Outcome<T: Sendable>: Sendable {
        var value: T
        var failed: MusicSource?
    }

    private func attempt<T: Sendable>(
        _ source: MusicSource,
        enabled: Bool,
        empty: T,
        timeout: Double = 10,
        _ operation: @escaping @Sendable () async throws -> T
    ) async -> Outcome<T> {
        guard enabled else { return Outcome(value: empty, failed: nil) }
        do {
            return Outcome(value: try await withTimeout(seconds: timeout, operation: operation), failed: nil)
        } catch {
            let klang = KlangError(error)
            return Outcome(value: empty, failed: klang.isCancellation ? nil : source)
        }
    }

    /// Durchsucht alle aktivierten Quellen parallel und sortiert die Ergebnisse.
    public func search(_ rawQuery: String, options: SearchOptions) async -> SearchResults {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return SearchResults(query: query) }

        let sources = options.sources
        let songs = options.includes(.songs)
        let artists = options.includes(.artists)
        let albums = options.includes(.albums)
        let playlists = options.includes(.playlists)
        let stations = options.includes(.stations)
        let jamendoOn = sources.contains(.jamendo) && jamendo.isConfigured
        let audiusSort: AudiusClient.SearchSort = {
            switch options.sort {
            case .popularity: return .popular
            case .newest: return .recent
            default: return .relevant
            }
        }()
        let trackLimit = options.category == .songs ? 50 : 25

        async let audiusTracks = attempt(.audius, enabled: songs && sources.contains(.audius), empty: [Track]()) {
            try await self.audius.searchTracks(query: query, sort: audiusSort, limit: trackLimit)
        }
        async let audiusArtists = attempt(.audius, enabled: artists && sources.contains(.audius), empty: [Artist]()) {
            try await self.audius.searchArtists(query: query, limit: 15)
        }
        async let audiusPlaylists = attempt(.audius, enabled: playlists && sources.contains(.audius), empty: [Playlist]()) {
            try await self.audius.searchPlaylists(query: query, limit: 15)
        }
        async let audiusAlbums = attempt(.audius, enabled: albums && sources.contains(.audius), empty: [Album]()) {
            try await self.audius.autocomplete(query: query, limit: 12).albums
        }
        async let openverseTracks = attempt(.openverse, enabled: songs && sources.contains(.openverse) && !jamendoOn, empty: [Track]()) {
            try await self.openverse.searchTracks(query: query, pageSize: 20)
        }
        async let jamendoTracks = attempt(.jamendo, enabled: songs && jamendoOn, empty: [Track]()) {
            try await self.jamendo.searchTracks(query: query, limit: trackLimit)
        }
        async let jamendoAlbums = attempt(.jamendo, enabled: albums && jamendoOn, empty: [Album]()) {
            try await self.jamendo.searchAlbums(query: query, limit: 10)
        }
        async let jamendoArtists = attempt(.jamendo, enabled: artists && jamendoOn, empty: [Artist]()) {
            try await self.jamendo.searchArtists(query: query, limit: 8)
        }
        async let jamendoPlaylists = attempt(.jamendo, enabled: playlists && jamendoOn, empty: [Playlist]()) {
            try await self.jamendo.searchPlaylists(query: query, limit: 8)
        }
        async let archiveAlbums = attempt(.internetArchive, enabled: albums && sources.contains(.internetArchive), empty: [Album](), timeout: 12) {
            try await self.archive.searchAlbums(query: query, rows: 12)
        }
        async let radioStations = attempt(.radioBrowser, enabled: stations && sources.contains(.radioBrowser), empty: [RadioStation]()) {
            try await self.radio.searchStations(name: query, order: .clickCount, limit: 15)
        }
        let appleOn = sources.contains(.appleMusic) && (songs || albums || artists)
        async let appleResults = attempt(.appleMusic, enabled: appleOn, empty: AppleSearchResult(), timeout: 12) {
            try await self.searchAppleMusic(query: query, songs: songs, albums: albums, artists: artists, songLimit: trackLimit)
        }

        let outcomes = await (
            audiusTracks, audiusArtists, audiusPlaylists, audiusAlbums,
            openverseTracks, jamendoTracks, jamendoAlbums, jamendoArtists, jamendoPlaylists,
            archiveAlbums, radioStations
        )
        let apple = await appleResults

        let failed: [MusicSource?] = [
            outcomes.0.failed, outcomes.1.failed, outcomes.2.failed, outcomes.3.failed,
            outcomes.4.failed, outcomes.5.failed, outcomes.6.failed, outcomes.7.failed, outcomes.8.failed,
            outcomes.9.failed, outcomes.10.failed, apple.failed
        ]

        // Apple Music zuerst: bei gleichen Titeln aus mehreren Quellen gewinnt die offizielle Fassung.
        let rankedTracks = SearchRanker.sortTracks(apple.value.tracks + outcomes.0.value + outcomes.5.value + outcomes.4.value, query: query, order: options.sort)
        let rankedArtists = SearchRanker.sortArtists(apple.value.artists + outcomes.1.value + outcomes.7.value, query: query, order: options.sort)
        let rankedAlbums = SearchRanker.sortAlbums(apple.value.albums + outcomes.3.value + outcomes.6.value + outcomes.9.value, query: query, order: options.sort)
        let rankedPlaylists = SearchRanker.sortPlaylists(outcomes.2.value + outcomes.8.value, query: query, order: options.sort)
        let rankedStations = SearchRanker.sortStations(outcomes.10.value, query: query, order: options.sort)
        let genres = options.category == .all ? SearchRanker.matchingGenres(query) : []

        let top = options.category == .all && options.sort == .relevance
            ? SearchRanker.topResult(
                query: query,
                tracks: rankedTracks,
                artists: rankedArtists,
                albums: rankedAlbums,
                playlists: rankedPlaylists,
                stations: rankedStations
            )
            : nil

        return SearchResults(
            query: query,
            topResult: top,
            tracks: rankedTracks,
            artists: rankedArtists,
            albums: rankedAlbums,
            playlists: rankedPlaylists,
            stations: rankedStations,
            genres: genres,
            failedSources: Array(Set(failed.compactMap { $0 })).sorted { $0.rawValue < $1.rawValue }
        )
    }

    /// Sucht bei Apple Music (Songs, Alben, Künstler:innen) und merkt sich vollständige Ergebnisse.
    private func searchAppleMusic(query: String, songs: Bool, albums: Bool, artists: Bool, songLimit: Int) async throws -> AppleSearchResult {
        let key = "\(appleMusic.country)|\(query.normalizedForSearch)|\(songs)|\(albums)|\(artists)|\(songLimit)"
        if let cached = await appleSearchCache.value(for: key) {
            return cached
        }
        async let tracks = attempt(.appleMusic, enabled: songs, empty: [Track]()) {
            try await self.appleMusic.searchSongs(query: query, limit: songLimit)
        }
        async let foundAlbums = attempt(.appleMusic, enabled: albums, empty: [Album]()) {
            try await self.appleMusic.searchAlbums(query: query, limit: 15)
        }
        async let foundArtists = attempt(.appleMusic, enabled: artists, empty: [Artist]()) {
            try await self.appleMusic.searchArtists(query: query, limit: 8)
        }
        let (trackOutcome, albumOutcome, artistOutcome) = await (tracks, foundAlbums, foundArtists)
        let failures = [trackOutcome.failed, albumOutcome.failed, artistOutcome.failed].compactMap { $0 }
        let result = AppleSearchResult(
            tracks: trackOutcome.value,
            albums: albumOutcome.value,
            artists: AppleMusicCatalogClient.attachingArtwork(to: artistOutcome.value, albums: albumOutcome.value, tracks: trackOutcome.value)
        )
        if failures.isEmpty {
            await appleSearchCache.insert(result, for: key)
        } else if result.tracks.isEmpty && result.albums.isEmpty && result.artists.isEmpty {
            // Nichts gefunden und mindestens eine Abfrage gescheitert (offline, Limit erreicht …).
            throw KlangError.network("Apple Music ist gerade nicht erreichbar.")
        }
        return result
    }

    /// Kandidaten für den Abgleich einer übernommenen Mediathek: schlanke Titelsuche über
    /// Audius und Jamendo (bzw. Openverse ohne Jamendo-Schlüssel).
    /// - Throws: Wenn keine der aktivierten Quellen erreichbar war.
    public func matchCandidates(for query: String, sources: Set<MusicSource>, limit: Int = 15) async throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let jamendoOn = sources.contains(.jamendo) && jamendo.isConfigured
        let audiusOn = sources.contains(.audius)
        let openverseOn = sources.contains(.openverse) && !jamendoOn
        guard audiusOn || jamendoOn || openverseOn else {
            throw KlangError.unsupported
        }
        async let audiusTracks = attempt(.audius, enabled: audiusOn, empty: [Track]()) {
            try await self.audius.searchTracks(query: trimmed, sort: .relevant, limit: limit)
        }
        async let jamendoTracks = attempt(.jamendo, enabled: jamendoOn, empty: [Track]()) {
            try await self.jamendo.searchTracks(query: trimmed, limit: limit)
        }
        async let openverseTracks = attempt(.openverse, enabled: openverseOn, empty: [Track]()) {
            try await self.openverse.searchTracks(query: trimmed, pageSize: limit)
        }
        let outcomes = await (audiusTracks, jamendoTracks, openverseTracks)
        let enabledCount = [audiusOn, jamendoOn, openverseOn].filter { $0 }.count
        let failedCount = [outcomes.0.failed, outcomes.1.failed, outcomes.2.failed].compactMap { $0 }.count
        if failedCount == enabledCount {
            throw KlangError.network("Die Musikquellen sind gerade nicht erreichbar.")
        }
        return outcomes.1.value + outcomes.0.value + outcomes.2.value
    }

    /// Vorschläge während der Eingabe (Verlauf, Genres, Autovervollständigung).
    /// - Parameter includeRemote: Autovervollständigung über Audius abfragen (aus, wenn die Quelle deaktiviert ist).
    public func suggestions(for text: String, recentQueries: [String] = [], includeRemote: Bool = true) async -> [SearchSuggestion] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let normalized = query.normalizedForSearch
        var result: [SearchSuggestion] = recentQueries
            .filter { $0.normalizedForSearch.hasPrefix(normalized) && $0.normalizedForSearch != normalized }
            .prefix(3)
            .map { SearchSuggestion(text: $0, kind: .recent) }
        result += SearchRanker.matchingGenres(query).prefix(2).map {
            SearchSuggestion(text: $0.name, kind: .genre, item: .genre($0))
        }
        if includeRemote, let auto = try? await withTimeout(seconds: 5, operation: { try await self.audius.autocomplete(query: query, limit: 5) }) {
            let texts = (auto.artists.map(\.name) + auto.tracks.map(\.title) + auto.albums.map(\.title))
                .filter { $0.normalizedForSearch != normalized }
                .uniqued(by: \.normalizedForSearch)
                .prefix(4)
            result += texts.map { SearchSuggestion(text: $0, kind: .query) }
            var items: [MusicItem] = []
            items += auto.artists.prefix(2).map { MusicItem.artist($0) }
            items += auto.tracks.prefix(3).map { MusicItem.track($0) }
            items += auto.albums.prefix(1).map { MusicItem.album($0) }
            items += auto.playlists.prefix(1).map { MusicItem.playlist($0) }
            result += items.map { SearchSuggestion(text: $0.title, kind: .item, item: $0) }
        }
        return result.uniqued(by: \.id)
    }

    // MARK: - Detailseiten

    public func albumDetail(for album: Album) async throws -> AlbumDetail {
        try await albumDetailCache.value(for: album.id) {
            switch album.source {
            case .audius:
                var detail = try await self.audius.albumDetail(id: album.sourceID)
                if let artistID = album.artistID.flatMap(MusicCatalog.parseID)?.sourceID {
                    let more = (try? await self.audius.artistAlbums(id: artistID, limit: 12)) ?? []
                    detail.moreByArtist = more.filter { $0.id != album.id }
                }
                return detail
            case .internetArchive:
                return try await self.archive.albumDetail(identifier: album.sourceID)
            case .jamendo:
                return try await self.jamendo.albumDetail(id: album.sourceID)
            case .appleMusic:
                var detail = try await self.appleMusic.albumDetail(id: album.sourceID)
                if let artistID = (detail.album.artistID ?? album.artistID).flatMap(MusicCatalog.parseID)?.sourceID {
                    let more = (try? await self.appleMusicAlbums(artistID: artistID)) ?? []
                    detail.moreByArtist = more.filter { $0.id != detail.album.id && $0.kind != .single }
                }
                return detail
            default:
                throw KlangError.unsupported
            }
        }
    }

    /// Diskografie bei Apple Music (eine Stunde zwischengespeichert).
    public func appleMusicAlbums(artistID: String) async throws -> [Album] {
        try await appleAlbumListCache.value(for: "\(appleMusic.country)|\(artistID)") {
            try await self.appleMusic.artistAlbums(id: artistID)
        }
    }

    /// Mehrere Apple-Music-Alben samt Titeln mit wenigen Anfragen (eine je 20 Alben).
    public func appleMusicAlbumDetails(ids: [String]) async throws -> [AlbumDetail] {
        try await appleMusic.albumDetails(ids: ids)
    }

    /// Lädt ein Album anhand der globalen ID (z. B. aus `Track.albumID`).
    public func albumDetail(id: String) async throws -> AlbumDetail {
        guard let parsed = Self.parseID(id) else { throw KlangError.notFound }
        if parsed.source == .jamendo && !jamendo.isConfigured {
            throw KlangError.missingCredentials("Jamendo")
        }
        let placeholder = Album(source: parsed.source, sourceID: parsed.sourceID, title: "", artistName: "")
        return try await albumDetail(for: placeholder)
    }

    public func playlistDetail(for playlist: Playlist) async throws -> PlaylistDetail {
        try await playlistDetailCache.value(for: playlist.id) {
            switch playlist.source {
            case .audius:
                return try await self.audius.playlistDetail(id: playlist.sourceID)
            case .jamendo:
                return try await self.jamendo.playlistDetail(id: playlist.sourceID)
            default:
                throw KlangError.unsupported
            }
        }
    }

    public func artistDetail(for artist: Artist) async throws -> ArtistDetail {
        try await artistDetailCache.value(for: artist.id) {
            switch artist.source {
            case .audius:
                let id = artist.sourceID
                async let freshArtist = try? self.audius.artist(id: id)
                async let topTracks = self.audius.artistTracks(id: id, sort: .plays, limit: 25)
                async let latest = try? self.audius.artistTracks(id: id, sort: .date, limit: 10)
                async let albums = try? self.audius.artistAlbums(id: id, limit: 20)
                async let playlists = try? self.audius.artistPlaylists(id: id, limit: 20)
                async let related = try? self.audius.relatedArtists(id: id, limit: 12)
                let top = try await topTracks
                return ArtistDetail(
                    artist: await freshArtist ?? artist,
                    topTracks: top,
                    latestTracks: await latest ?? [],
                    albums: await albums ?? [],
                    playlists: await playlists ?? [],
                    related: await related ?? []
                )
            case .jamendo:
                return try await self.jamendo.artistDetail(id: artist.sourceID)
            case .appleMusic:
                let detail = try await self.appleMusic.artistDetail(id: artist.sourceID, fallback: artist)
                await self.appleAlbumListCache.insert(detail.albums, for: "\(self.appleMusic.country)|\(artist.sourceID)")
                return detail
            default:
                throw KlangError.unsupported
            }
        }
    }

    /// Lädt eine Künstlerseite anhand der globalen ID (z. B. aus `Track.artistID`).
    public func artistDetail(id: String, name: String) async throws -> ArtistDetail {
        guard let parsed = Self.parseID(id) else { throw KlangError.notFound }
        if parsed.source == .jamendo && !jamendo.isConfigured {
            throw KlangError.missingCredentials("Jamendo")
        }
        let placeholder = Artist(source: parsed.source, sourceID: parsed.sourceID, name: name)
        return try await artistDetail(for: placeholder)
    }

    /// Ob für eine globale ID eine Detailseite geladen werden kann.
    public func canOpen(id: String?) -> Bool {
        guard let id, let parsed = Self.parseID(id) else { return false }
        switch parsed.source {
        case .audius, .internetArchive, .appleMusic: return true
        case .jamendo: return jamendo.isConfigured
        default: return false
        }
    }

    // MARK: - Genres & Stimmungen

    public func genreContent(for genre: Genre) async throws -> GenreContent {
        try await genreCache.value(for: genre.id) {
            let audiusGenre = genre.audiusGenre
            async let hot = self.audius.trendingWithArtists(genre: audiusGenre, time: .week, limit: 40)
            async let fresh = try? self.audius.searchTracks(query: "", genre: audiusGenre, sort: .recent, limit: 25)
            async let playlists = try? self.audius.searchPlaylists(query: genre.audiusGenre ?? genre.name, limit: 12)
            async let stations = try? self.radio.stations(tag: genre.radioTag ?? genre.name.lowercased(), limit: 12)
            let trending = try await hot
            return GenreContent(
                genre: genre,
                hotTracks: trending.tracks,
                newTracks: await fresh ?? [],
                playlists: await playlists ?? [],
                artists: Array(trending.artists.prefix(15)),
                stations: await stations ?? []
            )
        }
    }

    /// Titel passend zu einer Stimmung/Aktivität.
    public func moodTracks(_ mood: Mood, limit: Int = 50) async throws -> [Track] {
        try await trackCache.value(for: "mood|\(mood.id)") {
            let moods = Array(mood.audiusMoods.prefix(2))
            let genres: [String?] = mood.audiusGenres.isEmpty ? [nil] : Array(mood.audiusGenres.prefix(2)).map { Optional($0) }
            let query = mood.query ?? ""
            var lists: [[Track]] = []
            try await withThrowingTaskGroup(of: [Track].self) { group in
                for moodValue in moods {
                    for genre in genres {
                        group.addTask {
                            (try? await self.audius.searchTracks(query: query, genre: genre, mood: moodValue, sort: .popular, limit: 30)) ?? []
                        }
                    }
                }
                for try await list in group {
                    lists.append(list)
                }
            }
            let combined = [Track].interleaving(lists).uniqued(by: \.id)
            if combined.isEmpty { throw KlangError.notFound }
            return Array(combined.prefix(limit))
        }
    }

    // MARK: - Feeds

    public func trendingTracks(genre: String? = nil, time: AudiusClient.TimeRange = .week, limit: Int = 50) async throws -> [Track] {
        try await trackCache.value(for: "trending|\(genre ?? "-")|\(time.rawValue)|\(limit)") {
            try await self.audius.trendingTracks(genre: genre, time: time, limit: limit)
        }
    }

    /// Neue, aufstrebende Musik.
    public func newMusic(limit: Int = 40) async throws -> [Track] {
        try await trackCache.value(for: "underground|\(limit)") {
            try await self.audius.undergroundTrendingTracks(limit: limit)
        }
    }

    public func trendingPlaylists(limit: Int = 20) async throws -> [Playlist] {
        try await playlistCache.value(for: "trending|\(limit)") {
            try await self.audius.trendingPlaylists(time: .week, limit: limit)
        }
    }

    public func trendingAlbums(limit: Int = 20) async throws -> [Album] {
        try await albumCache.value(for: "trending|\(limit)") {
            try await self.audius.trendingAlbums(time: .month, limit: limit)
        }
    }

    /// Beliebte Konzertmitschnitte aus dem Live Music Archive.
    public func liveConcerts(limit: Int = 20) async throws -> [Album] {
        try await albumCache.value(for: "live|\(limit)") {
            try await self.archive.searchAlbums(collections: [.liveMusic], sort: .weeklyPopular, rows: limit)
        }
    }

    /// Beliebte Netlabel-Alben (Creative Commons).
    public func netlabelAlbums(limit: Int = 20) async throws -> [Album] {
        try await albumCache.value(for: "netlabels|\(limit)") {
            try await self.archive.searchAlbums(collections: [.netlabels], sort: .popular, rows: limit)
        }
    }

    /// Creative-Commons-Highlights (Jamendo direkt oder über Openverse).
    public func creativeCommonsHighlights(limit: Int = 20) async throws -> [Track] {
        let configured = jamendo.isConfigured
        return try await trackCache.value(for: "cc|\(configured)|\(limit)") {
            if configured {
                return try await self.jamendo.searchTracks(query: nil, order: .popularWeek, limit: limit)
            }
            return try await self.openverse.searchTracks(query: "", pageSize: min(limit, 20))
        }
    }

    /// Jamendo-Alben (nur mit Client-ID).
    public func jamendoAlbums(limit: Int = 20) async throws -> [Album] {
        guard jamendo.isConfigured else { return [] }
        return try await albumCache.value(for: "jamendo|\(limit)") {
            try await self.jamendo.popularAlbums(limit: limit)
        }
    }

    // MARK: - Radio

    public func topStations(countryCode: String, limit: Int = 30) async throws -> [RadioStation] {
        try await stationCache.value(for: "country|\(countryCode)|\(limit)") {
            try await self.radio.topStations(countryCode: countryCode, limit: limit)
        }
    }

    public func popularStationsWorldwide(limit: Int = 30) async throws -> [RadioStation] {
        try await stationCache.value(for: "world|\(limit)") {
            try await self.radio.topVotedStations(limit: limit)
        }
    }

    public func trendingStations(limit: Int = 30) async throws -> [RadioStation] {
        try await stationCache.value(for: "clicks|\(limit)") {
            try await self.radio.topClickedStations(limit: limit)
        }
    }

    public func stations(tag: String, countryCode: String? = nil, limit: Int = 30) async throws -> [RadioStation] {
        try await stationCache.value(for: "tag|\(tag)|\(countryCode ?? "-")|\(limit)") {
            try await self.radio.stations(tag: tag, countryCode: countryCode, limit: limit)
        }
    }

    // MARK: - Sender & Autoplay

    /// Ähnliche Titel (für Autoplay und „Sender erstellen“).
    public func similarTracks(to track: Track, excluding excluded: Set<String> = [], limit: Int = 25) async -> [Track] {
        var pools: [[Track]] = []
        let timeRange = AudiusClient.TimeRange.allCases.randomElement() ?? .week
        let audiusGenre = Genre.matching(track.genre)?.audiusGenre ?? track.genre

        switch track.source {
        case .audius:
            let artistSourceID = track.artistID.flatMap(Self.parseID)?.sourceID
            async let genrePool = resultOrDefault([Track]()) {
                try await self.trendingTracks(genre: audiusGenre, time: timeRange, limit: 50)
            }
            async let artistPool = resultOrDefault([Track]()) {
                guard let artistSourceID else { return [] }
                return try await self.audius.artistTracks(id: artistSourceID, sort: .plays, limit: 12)
            }
            async let moodPool = resultOrDefault([Track]()) {
                guard let mood = track.mood else { return [] }
                return try await self.audius.searchTracks(query: "", genre: audiusGenre, mood: mood, sort: .popular, limit: 25)
            }
            pools = [await genrePool, await moodPool, await artistPool]
        case .jamendo, .openverse:
            if jamendo.isConfigured {
                let tag = Genre.matching(track.genre)?.jamendoTag ?? track.genre?.lowercased()
                pools.append(await resultOrDefault([Track]()) {
                    try await self.jamendo.searchTracks(query: nil, tag: tag, order: .popularMonth, limit: 30)
                })
            } else {
                let query = Genre.matching(track.genre)?.jamendoTag ?? track.genre ?? track.artistName
                pools.append(await resultOrDefault([Track]()) {
                    try await self.openverse.searchTracks(query: query, page: Int.random(in: 1...3))
                })
            }
            pools.append(await resultOrDefault([Track]()) {
                try await self.trendingTracks(genre: audiusGenre, time: timeRange, limit: 30)
            })
        case .appleMusic:
            // Apple Music hat keine öffentliche „Ähnliche Titel“-Abfrage: beliebte Songs der Künstlerin/des Künstlers.
            // Ohne Rückfall auf andere Quellen, damit der Sender im Apple-Music-Katalog bleibt.
            if let artistSourceID = track.artistID.flatMap(Self.parseID)?.sourceID {
                let songs = await resultOrDefault([Track]()) {
                    try await self.appleMusic.artistTopSongs(id: artistSourceID, limit: 30)
                }
                return Array(
                    songs.shuffled()
                        .filter { $0.id != track.id && !excluded.contains($0.id) }
                        .uniqued(by: \.deduplicationKey)
                        .prefix(limit)
                )
            }
            return []
        case .internetArchive, .local, .radioBrowser:
            pools.append(await resultOrDefault([Track]()) {
                try await self.trendingTracks(genre: audiusGenre, time: timeRange, limit: 50)
            })
        }

        if pools.allSatisfy(\.isEmpty) {
            pools.append(await resultOrDefault([Track]()) { try await self.trendingTracks(limit: 50) })
        }
        let shuffled = pools.map { $0.shuffled() }
        return Array(
            [Track].interleaving(shuffled)
                .filter { $0.id != track.id && !excluded.contains($0.id) }
                .uniqued(by: \.deduplicationKey)
                .prefix(limit)
        )
    }

    /// Liefert die nächste Seite eines endlosen Senders.
    public func stationTracks(for seed: StationSeed, page: Int, excluding excluded: Set<String> = []) async throws -> [Track] {
        let tracks: [Track]
        switch seed {
        case .genre(let genre):
            let ranges = AudiusClient.TimeRange.allCases
            let range = ranges[page % ranges.count]
            async let trending = resultOrDefault([Track]()) {
                try await self.trendingTracks(genre: genre.audiusGenre, time: range, limit: 50)
            }
            async let fresh = resultOrDefault([Track]()) {
                try await self.audius.searchTracks(query: "", genre: genre.audiusGenre, sort: .popular, limit: 25, offset: page * 25)
            }
            tracks = [Track].interleaving([await trending, await fresh].map { $0.shuffled() })
        case .mood(let mood):
            tracks = try await moodTracks(mood, limit: 80).shuffled()
        case .track(let track):
            tracks = await similarTracks(to: track, excluding: excluded, limit: 30)
        case .artist(let artist) where artist.source == .appleMusic:
            let songs = try await appleMusic.artistTopSongs(id: artist.sourceID, limit: 40)
            tracks = songs.shuffled()
        case .artist(let artist):
            let detail = try? await artistDetail(for: artist)
            var pools: [[Track]] = [detail?.topTracks.shuffled() ?? []]
            for related in (detail?.related ?? []).shuffled().prefix(3) {
                pools.append(await resultOrDefault([Track]()) {
                    try await self.audius.artistTracks(id: related.sourceID, sort: .plays, limit: 6)
                })
            }
            tracks = [Track].interleaving(pools)
        case .trending:
            let ranges = AudiusClient.TimeRange.allCases
            let range = ranges[page % ranges.count]
            tracks = try await trendingTracks(time: range, limit: 50).shuffled()
        }
        let filtered = tracks.filter { !excluded.contains($0.id) }.uniqued(by: \.deduplicationKey)
        if filtered.isEmpty && tracks.isEmpty {
            throw KlangError.notFound
        }
        return filtered.isEmpty ? Array(tracks.prefix(20)) : Array(filtered.prefix(30))
    }
}
