import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Ermittelt Titel und Interpret zu Links von YouTube, SoundCloud und Spotify über deren
/// öffentliche oEmbed-Schnittstellen (ohne API-Schlüssel, ohne Anmeldung).
///
/// Datenschutz: Dabei wird nur die Video- bzw. Titeladresse an den jeweiligen Dienst gesendet.
public struct OEmbedResolver: Sendable {
    public struct Info: Hashable, Sendable {
        public var title: String
        public var author: String?
    }

    private struct Response: Decodable {
        let title: String?
        let author_name: String?
    }

    private let http: HTTPClient
    private let cache = ExpiringCache<String, Info>(lifetime: 24 * 60 * 60, maxEntries: 5_000)

    public init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    /// Ergänzt Titel und Interpret eines Eintrags. Nicht auflösbare Einträge (privat, gelöscht) bleiben unverändert.
    public func resolve(_ entry: TransferEntry) async -> TransferEntry {
        guard entry.needsResolution else { return entry }
        var resolved = entry
        do {
            if let videoID = entry.youtubeVideoID {
                let info = try await youtube(videoID: videoID)
                let split = TrackTitleCleaner.splitVideoTitle(info.title, channel: info.author)
                resolved.title = split.title
                resolved.artist = split.artist
            } else if let link = entry.link {
                switch TransferLinkParser.classify(link) {
                case .soundcloudTrack(let url):
                    let info = try await soundcloud(url: url)
                    let title = TrackTitleCleaner.stripByAuthor(info.title, author: info.author)
                    let split = TrackTitleCleaner.splitVideoTitle(title, channel: info.author)
                    resolved.title = split.title
                    resolved.artist = split.artist
                case .spotifyTrack:
                    // Spotify liefert per oEmbed nur den Titel, nicht den Interpreten.
                    let info = try await spotify(url: link)
                    resolved.title = info.title
                default:
                    break
                }
            }
        } catch {
            return entry
        }
        return resolved
    }

    public func youtube(videoID: String) async throws -> Info {
        let watchURL = "https://www.youtube.com/watch?v=\(videoID)"
        let url = try URL.build("https://www.youtube.com", path: "/oembed", query: [("url", watchURL), ("format", "json")])
        return try await load(url, cacheKey: "yt:\(videoID)")
    }

    public func soundcloud(url: URL) async throws -> Info {
        let endpoint = try URL.build("https://soundcloud.com", path: "/oembed", query: [("format", "json"), ("url", url.absoluteString)])
        return try await load(endpoint, cacheKey: "sc:\(url.absoluteString)")
    }

    public func spotify(url: URL) async throws -> Info {
        let endpoint = try URL.build("https://open.spotify.com", path: "/oembed", query: [("url", url.absoluteString)])
        return try await load(endpoint, cacheKey: "sp:\(url.absoluteString)")
    }

    private func load(_ url: URL, cacheKey: String) async throws -> Info {
        if let cached = await cache.value(for: cacheKey) { return cached }
        let response = try await http.decode(Response.self, from: url)
        guard let title = response.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            throw KlangError.notFound
        }
        let info = Info(title: title, author: response.author_name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty)
        await cache.insert(info, for: cacheKey)
        return info
    }
}
