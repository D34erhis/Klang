import Foundation

/// Ein abspielbarer Titel aus einer beliebigen Quelle.
public struct Track: Identifiable, Codable, Hashable, Sendable {
    /// Global eindeutige ID im Format `quelle:quell-id`.
    public var id: String
    public var source: MusicSource
    /// ID innerhalb der Quelle.
    public var sourceID: String
    public var title: String
    public var artistName: String
    /// Globale Künstler-ID (falls die Quelle Künstlerseiten kennt).
    public var artistID: String?
    public var albumTitle: String?
    /// Globale Album-ID (falls vorhanden).
    public var albumID: String?
    /// Dauer in Sekunden.
    public var duration: TimeInterval?
    public var artwork: Artwork?
    /// Direkt abspielbare URL (Stream oder Datei). Bei lokalen Titeln `nil` – siehe `localFileName`.
    public var streamURL: URL?
    /// Verlustfreie Variante (FLAC, ALAC, WAV), falls die Quelle eine anbietet.
    /// Der Player nutzt sie nur, wenn „Lossless“ aktiv ist, und fällt bei Fehlern auf `streamURL` zurück.
    public var losslessStreamURL: URL?
    public var genre: String?
    public var mood: String?
    public var releaseDate: Date?
    public var trackNumber: Int?
    public var playCount: Int?
    public var favoriteCount: Int?
    public var license: License?
    /// Songtext, sofern von der Quelle lizenziert mitgeliefert (z. B. Jamendo) oder in der Datei eingebettet.
    public var lyrics: String?
    /// Webseite des Titels zum Teilen.
    public var permalink: URL?
    /// Ob der Titel rechtmäßig offline gespeichert werden darf.
    public var isDownloadable: Bool
    public var isExplicit: Bool
    /// Dateiname im Import-Ordner (nur für lokale Titel).
    public var localFileName: String?
    /// Zusätzliche Informationen (z. B. BPM, Tonart) für die Titelinfo.
    public var extraInfo: [String: String]

    public init(
        id: String? = nil,
        source: MusicSource,
        sourceID: String,
        title: String,
        artistName: String,
        artistID: String? = nil,
        albumTitle: String? = nil,
        albumID: String? = nil,
        duration: TimeInterval? = nil,
        artwork: Artwork? = nil,
        streamURL: URL? = nil,
        losslessStreamURL: URL? = nil,
        genre: String? = nil,
        mood: String? = nil,
        releaseDate: Date? = nil,
        trackNumber: Int? = nil,
        playCount: Int? = nil,
        favoriteCount: Int? = nil,
        license: License? = nil,
        lyrics: String? = nil,
        permalink: URL? = nil,
        isDownloadable: Bool = false,
        isExplicit: Bool = false,
        localFileName: String? = nil,
        extraInfo: [String: String] = [:]
    ) {
        self.id = id ?? Track.makeID(source: source, sourceID: sourceID)
        self.source = source
        self.sourceID = sourceID
        self.title = title
        self.artistName = artistName
        self.artistID = artistID
        self.albumTitle = albumTitle
        self.albumID = albumID
        self.duration = duration
        self.artwork = artwork
        self.streamURL = streamURL
        self.losslessStreamURL = losslessStreamURL
        self.genre = genre
        self.mood = mood
        self.releaseDate = releaseDate
        self.trackNumber = trackNumber
        self.playCount = playCount
        self.favoriteCount = favoriteCount
        self.license = license
        self.lyrics = lyrics
        self.permalink = permalink
        self.isDownloadable = isDownloadable
        self.isExplicit = isExplicit
        self.localFileName = localFileName
        self.extraInfo = extraInfo
    }

    public static func makeID(source: MusicSource, sourceID: String) -> String {
        "\(source.rawValue):\(sourceID)"
    }

    public var isLocal: Bool { source == .local }

    /// Titel aus dem Apple-Music-Katalog (abgespielt von der Musik-App über das eigene Abo).
    public var isAppleMusic: Bool { source == .appleMusic }

    /// Kann der Titel grundsätzlich abgespielt werden (Stream, Datei oder Apple Music)?
    public var hasPlaybackSource: Bool {
        streamURL != nil || isLocal || localFileName != nil || isAppleMusic
    }

    /// „Künstler – Album“ bzw. nur der Künstler.
    public var subtitle: String {
        if let albumTitle, !albumTitle.isEmpty, albumTitle != title {
            return "\(artistName) – \(albumTitle)"
        }
        return artistName
    }

    /// Erscheinungsjahr, falls bekannt.
    public var year: Int? {
        guard let releaseDate else { return nil }
        return Calendar(identifier: .gregorian).component(.year, from: releaseDate)
    }

    /// Normalisierter Schlüssel zum Erkennen von Duplikaten über Quellen hinweg.
    public var deduplicationKey: String {
        "\(title.normalizedForSearch)|\(artistName.normalizedForSearch)"
    }
}
