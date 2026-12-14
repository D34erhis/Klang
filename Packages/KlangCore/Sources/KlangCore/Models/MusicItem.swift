import Foundation

/// Typunabhängiger Container für gemischte Listen (zuletzt gespielt, Top-Ergebnis, Suchverlauf …).
public enum MusicItem: Identifiable, Codable, Hashable, Sendable {
    case track(Track)
    case album(Album)
    case artist(Artist)
    case playlist(Playlist)
    case station(RadioStation)
    case genre(Genre)

    public var id: String {
        switch self {
        case .track(let t): return "track|\(t.id)"
        case .album(let a): return "album|\(a.id)"
        case .artist(let a): return "artist|\(a.id)"
        case .playlist(let p): return "playlist|\(p.id)"
        case .station(let s): return "station|\(s.id)"
        case .genre(let g): return "genre|\(g.id)"
        }
    }

    public var title: String {
        switch self {
        case .track(let t): return t.title
        case .album(let a): return a.title
        case .artist(let a): return a.name
        case .playlist(let p): return p.title
        case .station(let s): return s.name
        case .genre(let g): return g.name
        }
    }

    public var subtitle: String {
        switch self {
        case .track(let t): return "Song · \(t.artistName)"
        case .album(let a): return "\(a.kind.displayName) · \(a.artistName)"
        case .artist: return "Künstler:in"
        case .playlist(let p): return "Playlist · \(p.curatorName)"
        case .station(let s): return s.subtitle.isEmpty ? "Radiosender" : "Radiosender · \(s.subtitle)"
        case .genre: return "Genre"
        }
    }

    public var artwork: Artwork? {
        switch self {
        case .track(let t): return t.artwork
        case .album(let a): return a.artwork
        case .artist(let a): return a.artwork
        case .playlist(let p): return p.artwork
        case .station(let s): return Artwork(single: s.faviconURL?.upgradedToHTTPS)
        case .genre: return nil
        }
    }

    public var kindLabel: String {
        switch self {
        case .track: return "Song"
        case .album(let a): return a.kind.displayName
        case .artist: return "Künstler:in"
        case .playlist: return "Playlist"
        case .station: return "Radiosender"
        case .genre: return "Genre"
        }
    }

    /// Künstlerbilder werden rund dargestellt.
    public var prefersCircularArtwork: Bool {
        if case .artist = self { return true }
        return false
    }

    public var source: MusicSource? {
        switch self {
        case .track(let t): return t.source
        case .album(let a): return a.source
        case .artist(let a): return a.source
        case .playlist(let p): return p.source
        case .station: return .radioBrowser
        case .genre: return nil
        }
    }
}

/// Album inklusive Titelliste.
public struct AlbumDetail: Hashable, Sendable {
    public var album: Album
    public var tracks: [Track]
    public var moreByArtist: [Album]

    public init(album: Album, tracks: [Track], moreByArtist: [Album] = []) {
        self.album = album
        self.tracks = tracks
        self.moreByArtist = moreByArtist
    }

    public var totalDuration: TimeInterval {
        tracks.compactMap(\.duration).reduce(0, +)
    }
}

/// Playlist inklusive Titelliste.
public struct PlaylistDetail: Hashable, Sendable {
    public var playlist: Playlist
    public var tracks: [Track]

    public init(playlist: Playlist, tracks: [Track]) {
        self.playlist = playlist
        self.tracks = tracks
    }

    public var totalDuration: TimeInterval {
        tracks.compactMap(\.duration).reduce(0, +)
    }
}

/// Künstlerseite.
public struct ArtistDetail: Hashable, Sendable {
    public var artist: Artist
    public var topTracks: [Track]
    public var latestTracks: [Track]
    public var albums: [Album]
    public var playlists: [Playlist]
    public var related: [Artist]

    public init(
        artist: Artist,
        topTracks: [Track],
        latestTracks: [Track] = [],
        albums: [Album] = [],
        playlists: [Playlist] = [],
        related: [Artist] = []
    ) {
        self.artist = artist
        self.topTracks = topTracks
        self.latestTracks = latestTracks
        self.albums = albums
        self.playlists = playlists
        self.related = related
    }

    /// Neueste Veröffentlichung (für „Neueste Veröffentlichung“-Karte).
    public var latestRelease: Track? {
        latestTracks.max { ($0.releaseDate ?? .distantPast) < ($1.releaseDate ?? .distantPast) }
    }
}

/// Inhalte einer Genre-Seite.
public struct GenreContent: Hashable, Sendable {
    public var genre: Genre
    public var hotTracks: [Track]
    public var newTracks: [Track]
    public var playlists: [Playlist]
    public var artists: [Artist]
    public var stations: [RadioStation]

    public init(
        genre: Genre,
        hotTracks: [Track] = [],
        newTracks: [Track] = [],
        playlists: [Playlist] = [],
        artists: [Artist] = [],
        stations: [RadioStation] = []
    ) {
        self.genre = genre
        self.hotTracks = hotTracks
        self.newTracks = newTracks
        self.playlists = playlists
        self.artists = artists
        self.stations = stations
    }
}
