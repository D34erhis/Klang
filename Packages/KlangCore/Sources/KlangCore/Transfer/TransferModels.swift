import Foundation

/// Dienste, aus denen eine Mediathek übernommen werden kann.
public enum TransferService: String, Codable, Sendable, CaseIterable, Identifiable {
    case spotify
    case youtubeMusic
    case soundcloud
    case file

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .spotify: return "Spotify"
        case .youtubeMusic: return "YouTube Music"
        case .soundcloud: return "SoundCloud"
        case .file: return "Andere Dienste & Dateien"
        }
    }
}

/// Ein Titel aus einer fremden Mediathek – nur Metadaten, keine Audiodaten.
public struct TransferEntry: Hashable, Sendable, Codable {
    public var title: String
    public var artist: String
    public var album: String?
    /// Dauer in Sekunden.
    public var duration: TimeInterval?
    public var isrc: String?
    /// YouTube-Video-ID (Playlists aus Google Takeout enthalten nur diese).
    public var youtubeVideoID: String?
    /// Link zum Titel (z. B. SoundCloud); dient zur Auflösung von Titel und Interpret.
    public var link: URL?

    public init(
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval? = nil,
        isrc: String? = nil,
        youtubeVideoID: String? = nil,
        link: URL? = nil
    ) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.album = album?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.duration = duration
        self.isrc = isrc?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.youtubeVideoID = youtubeVideoID
        self.link = link
    }

    /// Titel und Interpret müssen erst noch ermittelt werden (z. B. per oEmbed).
    public var needsResolution: Bool { title.isEmpty }

    /// Erste:r Interpret:in (bei „A, B“, „A & B“ oder „A feat. B“).
    public var primaryArtist: String { TrackTitleCleaner.primaryArtist(artist) }

    /// „Interpret – Titel“ für Listen.
    public var displayText: String {
        if title.isEmpty {
            if let youtubeVideoID { return "YouTube-Video \(youtubeVideoID)" }
            return link?.absoluteString ?? "Unbekannter Titel"
        }
        return artist.isEmpty ? title : "\(artist) – \(title)"
    }

    /// Suchanfrage für den Katalog.
    public var searchQuery: String {
        let cleaned = TrackTitleCleaner.clean(title)
        return primaryArtist.isEmpty ? cleaned : "\(primaryArtist) \(cleaned)"
    }

    /// Schlüssel zum Erkennen doppelter Einträge (auch über Playlists hinweg).
    public var matchKey: String {
        if title.isEmpty {
            return "id|\(youtubeVideoID ?? link?.absoluteString ?? UUID().uuidString)"
        }
        return "\(TrackTitleCleaner.coreTitle(title))|\(primaryArtist.normalizedForSearch)"
    }
}

/// Eine übernommene Playlist (oder Lieblingssongs/Mediathek) mit ihren Einträgen.
public struct TransferPlaylist: Hashable, Sendable, Codable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case playlist
        /// Gelikte Titel („Lieblingssongs“) – werden als Favoriten übernommen.
        case likedSongs
        /// Gespeicherte Titel der Mediathek.
        case library
    }

    public var id: String
    public var name: String
    public var details: String?
    public var kind: Kind
    public var service: TransferService
    public var entries: [TransferEntry]
    /// Hinweis, z. B. wenn der Dienst den Inhalt nicht herausgibt.
    public var note: String?

    public init(
        id: String? = nil,
        name: String,
        details: String? = nil,
        kind: Kind = .playlist,
        service: TransferService,
        entries: [TransferEntry],
        note: String? = nil
    ) {
        self.id = id ?? "\(service.rawValue)|\(kind.rawValue)|\(name)"
        self.name = name
        self.details = details
        self.kind = kind
        self.service = service
        self.entries = entries
        self.note = note
    }
}

/// Ergebnis einer Dateiauswertung.
public struct TransferParseResult: Sendable {
    public var playlists: [TransferPlaylist]
    /// Hinweise zu Dateien oder Zeilen, die nicht übernommen werden konnten.
    public var warnings: [String]
    /// Aufsummierter Wiedergabeverlauf (wird in `finalized()` zu „Meistgehört“-Playlists).
    public var history: [String: ListeningHistoryItem]

    public init(playlists: [TransferPlaylist] = [], warnings: [String] = []) {
        self.playlists = playlists
        self.warnings = warnings
        history = [:]
    }

    public var entryCount: Int { playlists.reduce(0) { $0 + $1.entries.count } }

    /// Fasst Playlists gleichen Namens und Typs zusammen (z. B. aus mehreren Exportdateien).
    public mutating func merge(_ other: TransferParseResult) {
        for warning in other.warnings where !warnings.contains(warning) {
            warnings.append(warning)
        }
        for playlist in other.playlists {
            if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
                playlists[index].entries += playlist.entries
            } else {
                playlists.append(playlist)
            }
        }
        for (key, item) in other.history {
            if var existing = history[key] {
                existing.plays += item.plays
                existing.milliseconds += item.milliseconds
                if existing.entry.title.isEmpty, !item.entry.title.isEmpty { existing.entry = item.entry }
                history[key] = existing
            } else {
                history[key] = item
            }
        }
    }
}

/// Zuordnung eines fremden Eintrags zu einem Titel aus den freien Quellen.
public struct TransferMatch: Hashable, Sendable, Codable {
    public var entry: TransferEntry
    public var track: Track?
    /// Übereinstimmung 0…1.
    public var score: Double

    public init(entry: TransferEntry, track: Track?, score: Double) {
        self.entry = entry
        self.track = track
        self.score = score
    }
}

/// Ergebnis für eine Playlist.
public struct TransferPlaylistResult: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var kind: TransferPlaylist.Kind
    public var service: TransferService
    public var matches: [TransferMatch]
    /// ID der in Klang angelegten Playlist (wird von der App gesetzt).
    public var createdPlaylistID: UUID?
    public var note: String?

    public init(playlist: TransferPlaylist, matches: [TransferMatch], createdPlaylistID: UUID? = nil) {
        id = playlist.id
        name = playlist.name
        kind = playlist.kind
        service = playlist.service
        self.matches = matches
        self.createdPlaylistID = createdPlaylistID
        note = playlist.note
    }

    /// Gefundene Titel in Original-Reihenfolge (ohne Duplikate).
    public var matchedTracks: [Track] {
        matches.compactMap(\.track).uniqued(by: \.id)
    }

    public var unmatchedEntries: [TransferEntry] {
        matches.filter { $0.track == nil }.map(\.entry)
    }

    public var matchedCount: Int { matches.filter { $0.track != nil }.count }
}

/// Bericht einer Übertragung (wird gespeichert, damit nicht gefundene Titel später erneut gesucht werden können).
public struct TransferReport: Hashable, Sendable, Codable {
    public var date: Date
    public var service: TransferService
    public var results: [TransferPlaylistResult]

    public init(date: Date = Date(), service: TransferService, results: [TransferPlaylistResult]) {
        self.date = date
        self.service = service
        self.results = results
    }

    public var totalCount: Int { results.reduce(0) { $0 + $1.matches.count } }
    public var matchedCount: Int { results.reduce(0) { $0 + $1.matchedCount } }
    public var unmatchedCount: Int { totalCount - matchedCount }
}

/// Fortschritt einer laufenden Übertragung.
public struct TransferProgress: Sendable, Equatable {
    public enum Phase: String, Sendable {
        case resolving
        case matching
    }

    public var phase: Phase
    public var completed: Int
    public var total: Int
    public var currentText: String

    public init(phase: Phase, completed: Int, total: Int, currentText: String) {
        self.phase = phase
        self.completed = completed
        self.total = total
        self.currentText = currentText
    }

    public var fraction: Double { total > 0 ? min(Double(completed) / Double(total), 1) : 0 }
}
