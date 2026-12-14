import Foundation

/// Art eines Albums.
public enum AlbumKind: String, Codable, Sendable, Hashable {
    case album
    case single
    case ep
    case live
    case compilation

    public var displayName: String {
        switch self {
        case .album: return "Album"
        case .single: return "Single"
        case .ep: return "EP"
        case .live: return "Live-Aufnahme"
        case .compilation: return "Kompilation"
        }
    }
}

/// Ein Album bzw. eine zusammenhängende Veröffentlichung.
public struct Album: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var source: MusicSource
    public var sourceID: String
    public var title: String
    public var artistName: String
    public var artistID: String?
    public var artwork: Artwork?
    public var releaseDate: Date?
    public var genre: String?
    public var trackCount: Int?
    public var notes: String?
    public var license: License?
    public var permalink: URL?
    public var kind: AlbumKind
    public var playCount: Int?

    public init(
        id: String? = nil,
        source: MusicSource,
        sourceID: String,
        title: String,
        artistName: String,
        artistID: String? = nil,
        artwork: Artwork? = nil,
        releaseDate: Date? = nil,
        genre: String? = nil,
        trackCount: Int? = nil,
        notes: String? = nil,
        license: License? = nil,
        permalink: URL? = nil,
        kind: AlbumKind = .album,
        playCount: Int? = nil
    ) {
        self.id = id ?? Track.makeID(source: source, sourceID: sourceID)
        self.source = source
        self.sourceID = sourceID
        self.title = title
        self.artistName = artistName
        self.artistID = artistID
        self.artwork = artwork
        self.releaseDate = releaseDate
        self.genre = genre
        self.trackCount = trackCount
        self.notes = notes
        self.license = license
        self.permalink = permalink
        self.kind = kind
        self.playCount = playCount
    }

    public var year: Int? {
        guard let releaseDate else { return nil }
        return Calendar(identifier: .gregorian).component(.year, from: releaseDate)
    }
}

/// Künstler:in bzw. Urheber:in.
public struct Artist: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var source: MusicSource
    public var sourceID: String
    public var name: String
    public var handle: String?
    public var artwork: Artwork?
    public var coverImage: URL?
    public var bio: String?
    public var location: String?
    public var followerCount: Int?
    public var trackCount: Int?
    public var isVerified: Bool
    public var permalink: URL?

    public init(
        id: String? = nil,
        source: MusicSource,
        sourceID: String,
        name: String,
        handle: String? = nil,
        artwork: Artwork? = nil,
        coverImage: URL? = nil,
        bio: String? = nil,
        location: String? = nil,
        followerCount: Int? = nil,
        trackCount: Int? = nil,
        isVerified: Bool = false,
        permalink: URL? = nil
    ) {
        self.id = id ?? Track.makeID(source: source, sourceID: sourceID)
        self.source = source
        self.sourceID = sourceID
        self.name = name
        self.handle = handle
        self.artwork = artwork
        self.coverImage = coverImage
        self.bio = bio
        self.location = location
        self.followerCount = followerCount
        self.trackCount = trackCount
        self.isVerified = isVerified
        self.permalink = permalink
    }
}

/// Eine (redaktionelle oder nutzererstellte) Playlist einer Quelle.
public struct Playlist: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var source: MusicSource
    public var sourceID: String
    public var title: String
    public var curatorName: String
    public var curatorID: String?
    public var artwork: Artwork?
    public var notes: String?
    public var trackCount: Int?
    public var playCount: Int?
    public var favoriteCount: Int?
    public var updatedAt: Date?
    public var permalink: URL?

    public init(
        id: String? = nil,
        source: MusicSource,
        sourceID: String,
        title: String,
        curatorName: String,
        curatorID: String? = nil,
        artwork: Artwork? = nil,
        notes: String? = nil,
        trackCount: Int? = nil,
        playCount: Int? = nil,
        favoriteCount: Int? = nil,
        updatedAt: Date? = nil,
        permalink: URL? = nil
    ) {
        self.id = id ?? Track.makeID(source: source, sourceID: sourceID)
        self.source = source
        self.sourceID = sourceID
        self.title = title
        self.curatorName = curatorName
        self.curatorID = curatorID
        self.artwork = artwork
        self.notes = notes
        self.trackCount = trackCount
        self.playCount = playCount
        self.favoriteCount = favoriteCount
        self.updatedAt = updatedAt
        self.permalink = permalink
    }
}

/// Ein Internetradio-Sender.
public struct RadioStation: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var uuid: String
    public var name: String
    public var streamURL: URL
    public var homepage: URL?
    public var faviconURL: URL?
    public var tags: [String]
    public var country: String?
    public var countryCode: String?
    public var language: String?
    public var codec: String?
    public var bitrate: Int?
    public var isHLS: Bool
    public var votes: Int?
    public var clickCount: Int?

    public init(
        uuid: String,
        name: String,
        streamURL: URL,
        homepage: URL? = nil,
        faviconURL: URL? = nil,
        tags: [String] = [],
        country: String? = nil,
        countryCode: String? = nil,
        language: String? = nil,
        codec: String? = nil,
        bitrate: Int? = nil,
        isHLS: Bool = false,
        votes: Int? = nil,
        clickCount: Int? = nil
    ) {
        self.id = "radio:\(uuid)"
        self.uuid = uuid
        self.name = name
        self.streamURL = streamURL
        self.homepage = homepage
        self.faviconURL = faviconURL
        self.tags = tags
        self.country = country
        self.countryCode = countryCode
        self.language = language
        self.codec = codec
        self.bitrate = bitrate
        self.isHLS = isHLS
        self.votes = votes
        self.clickCount = clickCount
    }

    /// Bis zu drei Schlagwörter, z. B. „Pop · Rock · News“.
    public var displayTags: String {
        tags.prefix(3)
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " · ")
    }

    /// Untertitel für Listen, z. B. „Deutschland · Pop · Rock“.
    public var subtitle: String {
        var parts: [String] = []
        if let country, !country.isEmpty { parts.append(country) }
        let tagText = displayTags
        if !tagText.isEmpty { parts.append(tagText) }
        if parts.isEmpty, let codec { parts.append(codec) }
        return parts.joined(separator: " · ")
    }

    /// Qualitätsangabe, z. B. „MP3 · 128 kbit/s“.
    public var qualityText: String? {
        var parts: [String] = []
        if let codec, !codec.isEmpty, codec.uppercased() != "UNKNOWN" { parts.append(codec.uppercased()) }
        if let bitrate, bitrate > 0 { parts.append("\(bitrate) kbit/s") }
        if isHLS { parts.append("HLS") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
