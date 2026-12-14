import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - DTOs

struct OpenverseEnvelope: Decodable {
    let resultCount: Int?
    let pageCount: Int?
    let results: [Lossy<OpenverseAudioDTO>]
}

struct OpenverseAudioDTO: Decodable {
    struct AudioSet: Decodable {
        let title: String?
        let foreignLandingUrl: String?
        let creator: String?
        let creatorUrl: String?
    }

    let id: String
    let title: String?
    let foreignLandingUrl: String?
    let url: String?
    let creator: String?
    let creatorUrl: String?
    let license: String?
    let licenseVersion: String?
    let licenseUrl: String?
    let source: String?
    let category: String?
    let genres: [String]?
    let mature: Bool?
    let audioSet: AudioSet?
    let duration: Double?
    let thumbnail: String?
}

// MARK: - Client

/// Client für den offenen Openverse-Index (https://openverse.org) – liefert u. a.
/// den Creative-Commons-Katalog von Jamendo ohne eigenen API-Schlüssel.
public final class OpenverseClient: Sendable {
    public static let baseURL = "https://api.openverse.org/v1"

    private let http: HTTPClient

    public init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    /// Sucht Musiktitel aus dem Jamendo-Katalog (Volltext über Titel, Künstler:in und Schlagwörter).
    /// - Note: Anonyme Nutzung ist auf 20 Ergebnisse pro Seite begrenzt.
    public func searchTracks(query: String, page: Int = 1, pageSize: Int = 20) async throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try URL.build(Self.baseURL, path: "/audio/", query: [
            ("q", trimmed.isEmpty ? nil : trimmed),
            ("source", "jamendo"),
            ("category", "music"),
            ("mature", "false"),
            ("page", String(max(page, 1))),
            ("page_size", String(min(max(pageSize, 1), 20)))
        ])
        let envelope = try await http.decode(OpenverseEnvelope.self, from: url, decoder: Self.makeDecoder())
        return envelope.results.unwrapped().compactMap(Self.mapTrack)
    }

    // MARK: Mapping

    static func mapTrack(_ dto: OpenverseAudioDTO) -> Track? {
        if dto.mature == true { return nil }
        guard let title = dto.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              let streamURL = dto.url.flatMap(URL.init(httpString:)) else { return nil }

        let jamendoAlbumID = dto.audioSet?.foreignLandingUrl.flatMap { jamendoID(in: $0, kind: "album") }
        let jamendoArtistID = (dto.creatorUrl ?? dto.audioSet?.creatorUrl).flatMap { jamendoID(in: $0, kind: "artist") }
        let jamendoTrackID = dto.foreignLandingUrl.flatMap { jamendoID(in: $0, kind: "track") }

        let artwork: Artwork?
        if let albumID = jamendoAlbumID {
            artwork = JamendoClient.albumArtwork(albumID: albumID, trackID: jamendoTrackID)
        } else {
            artwork = Artwork(single: dto.thumbnail.flatMap(URL.init(httpString:)))
        }

        let license: License? = dto.license.map {
            License.creativeCommons(code: $0, version: dto.licenseVersion, url: dto.licenseUrl.flatMap(URL.init(httpString:)))
        }
        let genre = dto.genres?.first.flatMap { raw -> String in
            if let match = Genre.matching(raw) { return match.audiusGenre ?? match.name }
            return raw.prefix(1).uppercased() + raw.dropFirst()
        }

        return Track(
            // Jamendo-Titel bekommen ihre Jamendo-ID, damit sie quellübergreifend wiedererkannt werden.
            source: .openverse,
            sourceID: dto.id,
            title: title,
            artistName: dto.creator?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "Unbekannt",
            artistID: jamendoArtistID.map { Track.makeID(source: .jamendo, sourceID: $0) },
            albumTitle: dto.audioSet?.title?.nonEmpty,
            albumID: jamendoAlbumID.map { Track.makeID(source: .jamendo, sourceID: $0) },
            duration: dto.duration.map { $0 / 1000 },
            artwork: artwork,
            streamURL: streamURL,
            losslessStreamURL: LosslessAudio.jamendoFLACURL(for: streamURL),
            genre: genre,
            license: license,
            permalink: dto.foreignLandingUrl.flatMap(URL.init(httpString:)),
            isDownloadable: true,
            extraInfo: jamendoTrackID.map { ["Jamendo-ID": $0] } ?? [:]
        )
    }

    /// Extrahiert z. B. aus `https://www.jamendo.com/album/45992/dignity` die ID `45992`.
    static func jamendoID(in urlString: String, kind: String) -> String? {
        guard urlString.contains("jamendo.com") else { return nil }
        let parts = urlString.split(separator: "/").map(String.init)
        guard let index = parts.firstIndex(of: kind), index + 1 < parts.count else { return nil }
        let candidate = parts[index + 1]
        return candidate.allSatisfy(\.isNumber) ? candidate : nil
    }
}

extension String {
    /// `nil` für leere Strings.
    public var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
