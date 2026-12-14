import Foundation
import SwiftData
import KlangCore

/// JSON-Kodierung der Katalog-Modelle für die Datenbank.
///
/// Titel, Alben usw. werden als JSON-Daten gespeichert. So bleiben alle Metadaten
/// (Quelle, Lizenz, Cover-URLs, Stream-Adresse) erhalten, ohne dass das Datenbankschema
/// bei jeder Modelländerung migriert werden muss.
enum ModelCoding {
    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(value)) ?? Data()
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data, !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }
}

/// Woher eine Wiedergabe stammt (für „Zuletzt gespielt“).
enum PlaybackOrigin: Codable, Hashable, Identifiable {
    case item(MusicItem)
    case userPlaylist(id: UUID, name: String)
    case smartMix(SmartMix)
    case stationSeed(StationSeed)

    var id: String { key }

    var key: String {
        switch self {
        case .item(let item): return item.id
        case .userPlaylist(let id, _): return "userPlaylist|\(id.uuidString)"
        case .smartMix(let mix): return "mix|\(mix.rawValue)"
        case .stationSeed(let seed): return "seed|\(seed.title)"
        }
    }

    var title: String {
        switch self {
        case .item(let item): return item.title
        case .userPlaylist(_, let name): return name
        case .smartMix(let mix): return mix.title
        case .stationSeed(let seed): return seed.title
        }
    }
}

// MARK: - Titel der Mediathek

/// Ein Titel, den die Nutzerin oder der Nutzer gespeichert, favorisiert, geladen oder importiert hat.
@Model
final class LibraryTrack {
    @Attribute(.unique) var trackID: String
    var trackData: Data
    var title: String
    var artistName: String
    var albumTitle: String
    var genre: String
    var sourceRaw: String
    var duration: Double
    var artworkURLString: String?
    var isInLibrary: Bool
    var addedAt: Date
    var isFavorite: Bool
    var favoritedAt: Date?
    var playCount: Int
    var lastPlayedAt: Date?
    var downloadFileName: String?
    var downloadedAt: Date?
    var downloadSize: Int64
    var localFileName: String?

    init(track: Track) {
        trackID = track.id
        trackData = ModelCoding.encode(track)
        title = track.title
        artistName = track.artistName
        albumTitle = track.albumTitle ?? ""
        genre = track.genre ?? ""
        sourceRaw = track.source.rawValue
        duration = track.duration ?? 0
        artworkURLString = track.artwork?.url(forPointSize: 60)?.absoluteString
        isInLibrary = false
        addedAt = Date()
        isFavorite = false
        favoritedAt = nil
        playCount = 0
        lastPlayedAt = nil
        downloadFileName = nil
        downloadedAt = nil
        downloadSize = 0
        localFileName = track.localFileName
    }

    /// Der vollständige Titel (aus den gespeicherten JSON-Daten).
    var track: Track? {
        ModelCoding.decode(Track.self, from: trackData)
    }

    var source: MusicSource {
        MusicSource(rawValue: sourceRaw) ?? .audius
    }

    var artworkURL: URL? {
        artworkURLString.flatMap(URL.init(string:))
    }

    /// Aktualisiert die Metadaten (z. B. neue Cover-URL), ohne Nutzerdaten zu verändern.
    func update(with track: Track) {
        trackData = ModelCoding.encode(track)
        title = track.title
        artistName = track.artistName
        albumTitle = track.albumTitle ?? ""
        genre = track.genre ?? ""
        duration = track.duration ?? duration
        artworkURLString = track.artwork?.url(forPointSize: 60)?.absoluteString ?? artworkURLString
        if let fileName = track.localFileName {
            localFileName = fileName
        }
    }

    /// Wird der Eintrag noch gebraucht?
    var isOrphan: Bool {
        !isInLibrary && !isFavorite && downloadFileName == nil && localFileName == nil
    }
}

// MARK: - Eigene Playlists

@Model
final class UserPlaylist {
    @Attribute(.unique) var playlistID: UUID
    var name: String
    var details: String
    var createdAt: Date
    var updatedAt: Date
    @Attribute(.externalStorage) var coverImageData: Data?
    @Relationship(deleteRule: .cascade, inverse: \PlaylistEntry.playlist)
    var entries: [PlaylistEntry] = []

    init(name: String, details: String = "") {
        playlistID = UUID()
        self.name = name
        self.details = details
        createdAt = Date()
        updatedAt = Date()
        coverImageData = nil
    }

    /// Einträge in Playlist-Reihenfolge.
    var orderedEntries: [PlaylistEntry] {
        entries.sorted { lhs, rhs in
            lhs.position == rhs.position ? lhs.addedAt < rhs.addedAt : lhs.position < rhs.position
        }
    }

    var tracks: [Track] {
        orderedEntries.compactMap(\.track)
    }

    var totalDuration: TimeInterval {
        orderedEntries.reduce(0) { $0 + ($1.duration) }
    }

    /// Cover-URLs der ersten Titel (für das Mosaik-Cover).
    var mosaicArtworkURLs: [URL] {
        var seen = Set<String>()
        var urls: [URL] = []
        for entry in orderedEntries {
            guard let string = entry.artworkURLString, !seen.contains(string), let url = URL(string: string) else { continue }
            seen.insert(string)
            urls.append(url)
            if urls.count == 4 { break }
        }
        return urls
    }
}

@Model
final class PlaylistEntry {
    var entryID: UUID
    var position: Int
    var addedAt: Date
    var trackID: String
    var trackData: Data
    var title: String
    var artistName: String
    var duration: Double
    var artworkURLString: String?
    var playlist: UserPlaylist?

    init(track: Track, position: Int) {
        entryID = UUID()
        self.position = position
        addedAt = Date()
        trackID = track.id
        trackData = ModelCoding.encode(track)
        title = track.title
        artistName = track.artistName
        duration = track.duration ?? 0
        artworkURLString = track.artwork?.url(forPointSize: 60)?.absoluteString
    }

    var track: Track? {
        ModelCoding.decode(Track.self, from: trackData)
    }
}

// MARK: - Gespeicherte Alben, Künstler:innen und Playlists

@Model
final class SavedItem {
    /// `MusicItem.id`, z. B. „album|audius:abc“.
    @Attribute(.unique) var key: String
    var kindRaw: String
    var itemData: Data
    var title: String
    var subtitle: String
    var savedAt: Date

    init(item: MusicItem) {
        key = item.id
        kindRaw = SavedItem.kind(of: item)
        itemData = ModelCoding.encode(item)
        title = item.title
        subtitle = item.subtitle
        savedAt = Date()
    }

    var item: MusicItem? {
        ModelCoding.decode(MusicItem.self, from: itemData)
    }

    static func kind(of item: MusicItem) -> String {
        switch item {
        case .track: return "track"
        case .album: return "album"
        case .artist: return "artist"
        case .playlist: return "playlist"
        case .station: return "station"
        case .genre: return "genre"
        }
    }
}

// MARK: - Verlauf

/// Ein gespielter Titel (Grundlage für Verlauf, Mixe und Empfehlungen).
@Model
final class PlayEvent {
    var trackID: String
    var trackData: Data
    var title: String
    var artistName: String
    var artworkURLString: String?
    var playedAt: Date
    var contextTitle: String?

    init(track: Track, playedAt: Date = Date(), contextTitle: String?) {
        trackID = track.id
        trackData = ModelCoding.encode(track)
        title = track.title
        artistName = track.artistName
        artworkURLString = track.artwork?.url(forPointSize: 60)?.absoluteString
        self.playedAt = playedAt
        self.contextTitle = contextTitle
    }

    var track: Track? {
        ModelCoding.decode(Track.self, from: trackData)
    }
}

/// Zuletzt gespielte Alben, Playlists, Sender und Mixe.
@Model
final class RecentItem {
    @Attribute(.unique) var key: String
    var originData: Data
    var title: String
    var lastPlayedAt: Date

    init(origin: PlaybackOrigin) {
        key = origin.key
        originData = ModelCoding.encode(origin)
        title = origin.title
        lastPlayedAt = Date()
    }

    var origin: PlaybackOrigin? {
        ModelCoding.decode(PlaybackOrigin.self, from: originData)
    }
}

/// Suchverlauf: Suchbegriffe und angetippte Ergebnisse.
@Model
final class SearchHistoryEntry {
    @Attribute(.unique) var key: String
    var text: String
    var itemData: Data?
    var searchedAt: Date

    init(query: String) {
        key = "q|\(query.lowercased())"
        text = query
        itemData = nil
        searchedAt = Date()
    }

    init(item: MusicItem) {
        key = "i|\(item.id)"
        text = item.title
        itemData = ModelCoding.encode(item)
        searchedAt = Date()
    }

    var item: MusicItem? {
        ModelCoding.decode(MusicItem.self, from: itemData)
    }
}

/// Favorisierte Radiosender.
@Model
final class FavoriteStation {
    @Attribute(.unique) var stationID: String
    var stationData: Data
    var name: String
    var addedAt: Date
    var lastPlayedAt: Date?

    init(station: RadioStation) {
        stationID = station.id
        stationData = ModelCoding.encode(station)
        name = station.name
        addedAt = Date()
        lastPlayedAt = nil
    }

    var station: RadioStation? {
        ModelCoding.decode(RadioStation.self, from: stationData)
    }
}

enum KlangSchema {
    static let models: [any PersistentModel.Type] = [
        LibraryTrack.self,
        UserPlaylist.self,
        PlaylistEntry.self,
        SavedItem.self,
        PlayEvent.self,
        RecentItem.self,
        SearchHistoryEntry.self,
        FavoriteStation.self
    ]

    /// Erstellt den Datenbank-Container; bei einer beschädigten Datenbank wird neu begonnen.
    static func makeContainer() -> ModelContainer {
        let schema = Schema(models)
        let storeURL = FileLocations.applicationSupport.appendingPathComponent("Klang.store")
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        if let container = try? ModelContainer(for: schema, configurations: [configuration]) {
            return container
        }
        // Datenbank nicht lesbar (z. B. nach einem Absturz während des Schreibens): neu anlegen.
        for suffix in ["", "-shm", "-wal"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }
        if let container = try? ModelContainer(for: schema, configurations: [configuration]) {
            return container
        }
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        // Letzter Ausweg: Arbeitsspeicher-Datenbank, damit die App trotzdem startet.
        return try! ModelContainer(for: schema, configurations: [memory])
    }
}
