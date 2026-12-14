import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - DTOs

struct ArchiveSearchEnvelope: Decodable {
    struct Response: Decodable {
        let numFound: Int?
        let docs: [Lossy<ArchiveDocDTO>]
    }
    let response: Response
}

struct ArchiveDocDTO: Decodable {
    let identifier: String
    let title: StringOrArray?
    let creator: StringOrArray?
    let date: StringOrArray?
    let licenseurl: StringOrArray?
    let downloads: FlexibleInt?
    let subject: StringOrArray?
    let description: StringOrArray?
}

struct ArchiveMetadataEnvelope: Decodable {
    let metadata: ArchiveItemMetadataDTO?
    let files: [Lossy<ArchiveFileDTO>]?
}

struct ArchiveItemMetadataDTO: Decodable {
    let identifier: StringOrArray?
    let title: StringOrArray?
    let creator: StringOrArray?
    let date: StringOrArray?
    let description: StringOrArray?
    let subject: StringOrArray?
    let licenseurl: StringOrArray?
    let collection: StringOrArray?
    let venue: StringOrArray?
    let coverage: StringOrArray?
    /// „true“ bei Elementen, die nur gestreamt, aber nicht heruntergeladen werden dürfen.
    let accessRestrictedItem: StringOrArray?

    enum CodingKeys: String, CodingKey {
        case identifier, title, creator, date, description, subject, licenseurl, collection, venue, coverage
        case accessRestrictedItem = "access-restricted-item"
    }

    /// Nur Streaming erlaubt (z. B. Soundboard-Mitschnitte in der Sammlung „stream_only“).
    var isStreamOnly: Bool {
        (collection?.values ?? []).contains("stream_only") || accessRestrictedItem?.first?.lowercased() == "true"
    }
}

struct ArchiveFileDTO: Decodable {
    let name: String
    let format: String?
    /// „true“, wenn die Datei nicht öffentlich abrufbar ist (z. B. gesperrte FLAC-Originale).
    let `private`: FlexibleString?
    /// Bei abgeleiteten Dateien (z. B. MP3) der Name der Originaldatei (oft FLAC).
    let original: StringOrArray?
    let title: StringOrArray?
    let track: StringOrArray?
    let length: StringOrArray?
    let creator: StringOrArray?
    let album: StringOrArray?
    let size: FlexibleString?
}

// MARK: - Client

/// Client für das Internet Archive (Netlabels unter CC-Lizenzen und das Live Music Archive).
public final class InternetArchiveClient: Sendable {
    public enum Collection: String, Sendable, CaseIterable {
        /// Netlabel-Veröffentlichungen, überwiegend Creative Commons.
        case netlabels
        /// Live Music Archive: Konzertmitschnitte tauschfreundlicher Bands.
        case liveMusic

        var filter: String {
            switch self {
            case .netlabels: return "(collection:(netlabels) AND mediatype:(audio))"
            case .liveMusic: return "(collection:(etree) AND mediatype:(etree))"
            }
        }

        public var displayName: String {
            switch self {
            case .netlabels: return "Netlabels"
            case .liveMusic: return "Live Music Archive"
            }
        }
    }

    public enum Sort: String, Sendable {
        case popular = "downloads desc"
        case newest = "publicdate desc"
        case weeklyPopular = "week desc"
    }

    public static let baseURL = "https://archive.org"

    private let http: HTTPClient

    public init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    /// Sucht Alben/Konzerte. Ohne Suchbegriff werden die beliebtesten Einträge geliefert.
    public func searchAlbums(
        query: String? = nil,
        collections: [Collection] = Collection.allCases,
        sort: Sort = .popular,
        rows: Int = 30,
        page: Int = 1
    ) async throws -> [Album] {
        let collectionFilter = collections.map(\.filter).joined(separator: " OR ")
        var q = "(\(collectionFilter))"
        if let query, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let sanitized = Self.sanitize(query)
            if !sanitized.isEmpty {
                q += " AND (title:(\(sanitized)) OR creator:(\(sanitized)) OR subject:(\(sanitized)))"
            }
        }
        let fields = ["identifier", "title", "creator", "date", "licenseurl", "downloads", "subject", "description"]
        var params: [(String, String?)] = [("q", q)]
        params += fields.map { ("fl[]", $0) }
        params += [
            ("sort[]", sort.rawValue),
            ("rows", String(rows)),
            ("page", String(page)),
            ("output", "json")
        ]
        let url = try URL.build(Self.baseURL, path: "/advancedsearch.php", query: params)
        let envelope = try await http.decode(ArchiveSearchEnvelope.self, from: url)
        return envelope.response.docs.unwrapped().compactMap { doc in
            let isLive = collections == [.liveMusic] || doc.identifier.contains(".sbd.") || doc.identifier.contains(".aud.")
            return Self.mapAlbum(doc, isLive: isLive)
        }
    }

    /// Lädt ein Album/Konzert mit allen abspielbaren Titeln.
    public func albumDetail(identifier: String) async throws -> AlbumDetail {
        let url = try URL.build(Self.baseURL, path: "/metadata/\(URL.encodePathComponent(identifier))")
        let envelope = try await http.decode(ArchiveMetadataEnvelope.self, from: url)
        guard let metadata = envelope.metadata else { throw KlangError.notFound }

        let collections = metadata.collection?.values ?? []
        let isLive = collections.contains("etree")
        let creator = metadata.creator?.first ?? "Verschiedene Interpret:innen"
        let album = Album(
            source: .internetArchive,
            sourceID: identifier,
            title: metadata.title?.first ?? identifier,
            artistName: creator,
            artistID: nil,
            artwork: Self.artwork(for: identifier),
            releaseDate: DateParser.parse(metadata.date?.first),
            genre: Self.genre(fromSubjects: metadata.subject?.values ?? []),
            trackCount: nil,
            notes: metadata.description?.first?.strippingHTML,
            license: License.creativeCommons(fromURLString: metadata.licenseurl?.first),
            permalink: URL(string: "\(Self.baseURL)/details/\(URL.encodePathComponent(identifier))"),
            kind: isLive ? .live : .album
        )

        let files = (envelope.files ?? []).unwrapped()
        let tracks = Self.playableTracks(from: files, identifier: identifier, album: album, allowsDownload: !metadata.isStreamOnly)
        guard !tracks.isEmpty else {
            throw KlangError.notPlayable("Dieses Archiv-Element enthält keine abspielbaren Audiodateien.")
        }
        var resolvedAlbum = album
        resolvedAlbum.trackCount = tracks.count
        return AlbumDetail(album: resolvedAlbum, tracks: tracks)
    }

    // MARK: - Helpers

    static func artwork(for identifier: String) -> Artwork? {
        Artwork(single: URL(string: "\(baseURL)/services/img/\(URL.encodePathComponent(identifier))"))
    }

    /// - Parameter allowsDownload: `false` für Elemente, die nur gestreamt werden dürfen.
    static func playableTracks(from allFiles: [ArchiveFileDTO], identifier: String, album: Album, allowsDownload: Bool = true) -> [Track] {
        let preferredFormats = ["VBR MP3", "MP3", "128Kbps MP3", "64Kbps MP3", "Flac", "24bit Flac", "Apple Lossless Audio"]
        // Gesperrte Dateien („private“) sind nicht abrufbar.
        let files = allFiles.filter { $0.`private`?.value.lowercased() != "true" }
        var chosen: [ArchiveFileDTO] = []
        for format in preferredFormats {
            chosen = files.filter { $0.format == format }
            if !chosen.isEmpty { break }
        }
        let filesByName = Dictionary(files.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        func downloadURL(_ name: String) -> URL? {
            let encodedPath = name
                .split(separator: "/", omittingEmptySubsequences: false)
                .map { URL.encodePathComponent(String($0)) }
                .joined(separator: "/")
            return URL(string: "\(baseURL)/download/\(URL.encodePathComponent(identifier))/\(encodedPath)")
        }
        let tracks = chosen.map { file -> Track in
            // Verlustfreies Original (z. B. FLAC hinter einer MP3-Ableitung), sofern abspielbar.
            let losslessURL = file.original?.first
                .flatMap { filesByName[$0] }
                .flatMap { original -> URL? in
                    guard let format = original.format, LosslessAudio.archiveFormats.contains(format) else { return nil }
                    return downloadURL(original.name)
                }
            let title = file.title?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trackNumber = file.track?.first
                .flatMap { $0.split(separator: "/").first }
                .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let fileName = file.name.split(separator: "/").last.map(String.init) ?? file.name
            return Track(
                source: .internetArchive,
                sourceID: "\(identifier)/\(file.name)",
                title: (title?.isEmpty == false ? title : nil) ?? fileName.cleanedFileTitle,
                artistName: file.creator?.first ?? album.artistName,
                artistID: nil,
                albumTitle: album.title,
                albumID: album.id,
                duration: parseLength(file.length?.first),
                artwork: album.artwork,
                streamURL: downloadURL(file.name),
                losslessStreamURL: losslessURL,
                genre: album.genre,
                releaseDate: album.releaseDate,
                trackNumber: trackNumber,
                license: album.license,
                permalink: album.permalink,
                isDownloadable: allowsDownload
            )
        }
        return tracks.sorted { lhs, rhs in
            switch (lhs.trackNumber, rhs.trackNumber) {
            case let (l?, r?) where l != r: return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.sourceID.localizedStandardCompare(rhs.sourceID) == .orderedAscending
            }
        }
    }

    /// „04:29“ → 269, „1:02:03“ → 3723, „269.53“ → 269.53
    static func parseLength(_ raw: String?) -> TimeInterval? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        if raw.contains(":") {
            let parts = raw.split(separator: ":").compactMap { Double($0) }
            guard !parts.isEmpty else { return nil }
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        return Double(raw)
    }

    static func mapAlbum(_ doc: ArchiveDocDTO, isLive: Bool) -> Album? {
        guard let title = doc.title?.first?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        return Album(
            source: .internetArchive,
            sourceID: doc.identifier,
            title: title,
            artistName: doc.creator?.first ?? "Verschiedene Interpret:innen",
            artistID: nil,
            artwork: artwork(for: doc.identifier),
            releaseDate: DateParser.parse(doc.date?.first),
            genre: genre(fromSubjects: doc.subject?.values ?? []),
            trackCount: nil,
            notes: doc.description?.first?.strippingHTML,
            license: License.creativeCommons(fromURLString: doc.licenseurl?.first),
            permalink: URL(string: "\(baseURL)/details/\(URL.encodePathComponent(doc.identifier))"),
            kind: isLive ? .live : .album,
            playCount: doc.downloads?.value
        )
    }

    /// Leitet ein Genre aus den IA-Schlagwörtern ab.
    static func genre(fromSubjects subjects: [String]) -> String? {
        let tokens = subjects
            .flatMap { $0.split(separator: ";") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        for token in tokens {
            if let genre = Genre.matching(token) { return genre.audiusGenre ?? genre.name }
        }
        return nil
    }

    /// Entfernt Lucene-Sonderzeichen aus Suchanfragen.
    static func sanitize(_ query: String) -> String {
        let forbidden = CharacterSet(charactersIn: "+-&|!(){}[]^\"~*?:\\/")
        let cleaned = query.unicodeScalars.map { forbidden.contains($0) ? " " : String($0) }.joined()
        return cleaned
            .split(separator: " ")
            .map(String.init)
            .filter { !["and", "or", "not"].contains($0.lowercased()) }
            .joined(separator: " ")
    }
}
