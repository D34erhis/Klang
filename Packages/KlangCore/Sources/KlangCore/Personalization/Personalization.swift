import Foundation

/// Ein Wiedergabe-Ereignis aus dem lokalen Verlauf.
public struct ListeningEvent: Hashable, Sendable, Codable {
    public var track: Track
    public var playedAt: Date

    public init(track: Track, playedAt: Date) {
        self.track = track
        self.playedAt = playedAt
    }
}

/// Verweis auf eine:n Künstler:in im Hörprofil.
public struct ArtistReference: Hashable, Sendable, Codable {
    public var id: String?
    public var name: String

    public init(id: String?, name: String) {
        self.id = id
        self.name = name
    }
}

/// Lokales Hörprofil – wird ausschließlich auf dem Gerät berechnet.
public struct ListeningProfile: Hashable, Sendable {
    /// Audius-Genre-Werte nach Gewicht sortiert.
    public var topGenres: [String]
    public var topArtists: [ArtistReference]
    public var totalPlays: Int

    public init(topGenres: [String] = [], topArtists: [ArtistReference] = [], totalPlays: Int = 0) {
        self.topGenres = topGenres
        self.topArtists = topArtists
        self.totalPlays = totalPlays
    }

    public var isEmpty: Bool { totalPlays == 0 && topGenres.isEmpty }

    /// Berechnet Lieblingsgenres und -künstler:innen. Jüngere Wiedergaben zählen stärker
    /// (Halbwertszeit 21 Tage), Favoriten zählen wie drei Wiedergaben.
    public static func build(events: [ListeningEvent], favorites: [Track], now: Date = Date()) -> ListeningProfile {
        var genreWeights: [String: Double] = [:]
        var artistWeights: [String: (ArtistReference, Double)] = [:]
        let halfLife: Double = 21 * 24 * 3600

        func add(_ track: Track, weight: Double) {
            if let genre = Genre.matching(track.genre)?.audiusGenre ?? track.genre, !genre.isEmpty {
                genreWeights[genre, default: 0] += weight
            }
            let key = track.artistID ?? track.artistName.normalizedForSearch
            guard !key.isEmpty else { return }
            let reference = ArtistReference(id: track.artistID, name: track.artistName)
            let existing = artistWeights[key]?.1 ?? 0
            artistWeights[key] = (reference, existing + weight)
        }

        for event in events {
            let age = max(now.timeIntervalSince(event.playedAt), 0)
            add(event.track, weight: pow(0.5, age / halfLife))
        }
        for favorite in favorites {
            add(favorite, weight: 3)
        }

        let genres = genreWeights.sorted { $0.value > $1.value }.map(\.key)
        let artists = artistWeights.values.sorted { $0.1 > $1.1 }.map(\.0)
        return ListeningProfile(topGenres: Array(genres.prefix(6)), topArtists: Array(artists.prefix(12)), totalPlays: events.count)
    }
}

/// Automatisch erstellte Playlists.
public enum SmartMix: String, CaseIterable, Sendable, Identifiable, Codable {
    case favoritesMix
    case discoveryMix
    case chillMix
    case rediscover
    case mostPlayed
    case recentlyAdded

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .favoritesMix: return "Lieblingsmix"
        case .discoveryMix: return "Neu für dich"
        case .chillMix: return "Chill-Mix"
        case .rediscover: return "Wiederentdecken"
        case .mostPlayed: return "Meistgespielt"
        case .recentlyAdded: return "Zuletzt hinzugefügt"
        }
    }

    public var subtitle: String {
        switch self {
        case .favoritesMix: return "Deine Lieblingssongs, jede Woche neu gemischt"
        case .discoveryMix: return "Neue Musik, die zu dir passt"
        case .chillMix: return "Entspannte Musik nach deinem Geschmack"
        case .rediscover: return "Songs, die du länger nicht gehört hast"
        case .mostPlayed: return "Deine meistgehörten Titel"
        case .recentlyAdded: return "Neu in deiner Mediathek"
        }
    }

    public var symbolName: String {
        switch self {
        case .favoritesMix: return "heart.fill"
        case .discoveryMix: return "sparkles"
        case .chillMix: return "leaf.fill"
        case .rediscover: return "clock.arrow.circlepath"
        case .mostPlayed: return "flame.fill"
        case .recentlyAdded: return "plus.circle.fill"
        }
    }

    public var gradientStartHex: String {
        switch self {
        case .favoritesMix: return "#FF2D55"
        case .discoveryMix: return "#5E5CE6"
        case .chillMix: return "#30B0C7"
        case .rediscover: return "#FF9F0A"
        case .mostPlayed: return "#FF453A"
        case .recentlyAdded: return "#34C759"
        }
    }

    public var gradientEndHex: String {
        switch self {
        case .favoritesMix: return "#AF52DE"
        case .discoveryMix: return "#0A84FF"
        case .chillMix: return "#34C759"
        case .rediscover: return "#FF375F"
        case .mostPlayed: return "#FF9F0A"
        case .recentlyAdded: return "#30B0C7"
        }
    }

    /// Mixe, für die Daten aus dem Netz geladen werden.
    public var needsNetwork: Bool {
        self == .discoveryMix || self == .chillMix
    }
}

/// Erstellt die lokal berechenbaren Mixe.
public enum SmartMixBuilder {
    /// Wochen-Schlüssel, damit Mixe innerhalb einer Woche stabil bleiben.
    public static func weekSeed(for date: Date = Date(), calendar: Calendar = Calendar(identifier: .iso8601)) -> String {
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return "\(components.yearForWeekOfYear ?? 0)-\(components.weekOfYear ?? 0)"
    }

    /// Lieblingsmix: Favoriten + meistgespielte Titel, wöchentlich deterministisch gemischt.
    /// - Parameter library: Songs der Mediathek, die den Mix auffüllen, solange es zu wenige
    ///   Lieblings- und meistgespielte Titel gibt.
    public static func favoritesMix(favorites: [Track], mostPlayed: [Track], library: [Track] = [], seed: String, limit: Int = 50) -> [Track] {
        var generator = SeededRandomGenerator(seedString: "favorites-\(seed)")
        var pool = (favorites + mostPlayed.prefix(30)).uniqued(by: \.id)
        if pool.count < limit, !library.isEmpty {
            let known = Set(pool.map(\.id))
            let fill = library.uniqued(by: \.id).filter { !known.contains($0.id) }.shuffled(using: &generator)
            pool += fill.prefix(limit - pool.count)
        }
        return Array(pool.shuffled(using: &generator).prefix(limit))
    }

    /// Titel, die mindestens zweimal, aber seit `minimumAge` nicht mehr gespielt wurden.
    public static func rediscover(events: [ListeningEvent], now: Date = Date(), minimumAge: TimeInterval = 30 * 24 * 3600, limit: Int = 40) -> [Track] {
        var playCounts: [String: Int] = [:]
        var lastPlayed: [String: Date] = [:]
        var tracks: [String: Track] = [:]
        for event in events {
            let id = event.track.id
            playCounts[id, default: 0] += 1
            tracks[id] = event.track
            if let existing = lastPlayed[id] {
                lastPlayed[id] = max(existing, event.playedAt)
            } else {
                lastPlayed[id] = event.playedAt
            }
        }
        return playCounts
            .filter { $0.value >= 2 && now.timeIntervalSince(lastPlayed[$0.key] ?? now) >= minimumAge }
            .sorted { $0.value > $1.value }
            .compactMap { tracks[$0.key] }
            .prefix(limit)
            .map { $0 }
    }

    /// Meistgespielte Titel nach Anzahl.
    public static func mostPlayed(events: [ListeningEvent], limit: Int = 50) -> [Track] {
        var counts: [String: Int] = [:]
        var tracks: [String: Track] = [:]
        for event in events {
            counts[event.track.id, default: 0] += 1
            tracks[event.track.id] = event.track
        }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .compactMap { tracks[$0.key] }
    }
}

extension MusicCatalog {
    /// „Neu für dich“: angesagte Titel aus deinen Lieblingsgenres, die du noch nicht kennst.
    public func discoveryMix(profile: ListeningProfile, knownTrackIDs: Set<String>, limit: Int = 40) async -> [Track] {
        let genres = profile.topGenres.isEmpty ? [String?.none] : Array(profile.topGenres.prefix(3)).map { Optional($0) }
        var pools: [[Track]] = []
        for genre in genres {
            pools.append(await resultOrDefault([Track]()) {
                try await self.trendingTracks(genre: genre, time: .week, limit: 40)
            })
        }
        pools.append(await resultOrDefault([Track]()) { try await self.newMusic(limit: 40) })
        var generator = SeededRandomGenerator(seedString: "discovery-\(SmartMixBuilder.weekSeed())")
        let shuffled = pools.map { $0.shuffled(using: &generator) }
        return Array(
            [Track].interleaving(shuffled)
                .filter { !knownTrackIDs.contains($0.id) }
                .uniqued(by: \.deduplicationKey)
                .prefix(limit)
        )
    }

    /// „Chill-Mix“: entspannte Titel, bevorzugt aus deinen Genres.
    public func chillMix(profile: ListeningProfile, limit: Int = 40) async -> [Track] {
        let genres = Array(profile.topGenres.prefix(2))
        var pools: [[Track]] = []
        for genre in genres {
            pools.append(await resultOrDefault([Track]()) {
                try await self.audius.searchTracks(query: "", genre: genre, mood: "Peaceful", sort: .popular, limit: 25)
            })
        }
        pools.append(await resultOrDefault([Track]()) {
            try await self.audius.searchTracks(query: "", genre: "Lo-Fi", mood: "Easygoing", sort: .popular, limit: 25)
        })
        pools.append(await resultOrDefault([Track]()) {
            try await self.audius.searchTracks(query: "", mood: "Peaceful", sort: .popular, limit: 25)
        })
        var generator = SeededRandomGenerator(seedString: "chill-\(SmartMixBuilder.weekSeed())")
        let shuffled = pools.map { $0.shuffled(using: &generator) }
        return Array([Track].interleaving(shuffled).uniqued(by: \.deduplicationKey).prefix(limit))
    }
}

/// Namen für Beschreibungen wie „Mit A, B und C“.
public enum ArtistNames {
    /// Bis zu `limit` verschiedene Namen in der gegebenen Reihenfolge. Gemeinsame Angaben wie
    /// „JAŸ-Z & Kanye West“ erscheinen nicht zusätzlich zu „Kanye West“; steht die gemeinsame
    /// Angabe zuerst da, ersetzt der kürzere Name sie.
    public static func distinct(_ names: [String], limit: Int = 4) -> [String] {
        var result: [String] = []
        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.searchTokens.isEmpty else { continue }
            if result.contains(where: { name.containsWords(of: $0) }) { continue }
            if result.contains(where: { $0.containsWords(of: name) }) {
                let first = result.firstIndex { $0.containsWords(of: name) } ?? result.endIndex
                result = result.enumerated()
                    .filter { $0.offset == first || !$0.element.containsWords(of: name) }
                    .map { $0.offset == first ? name : $0.element }
                continue
            }
            guard result.count < limit else { continue }
            result.append(name)
        }
        return result
    }
}
