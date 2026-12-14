import Foundation

/// Erkennt Links von YouTube (Music), SoundCloud und Spotify.
public enum TransferLinkParser {
    public enum LinkKind: Equatable, Sendable {
        case youtubeVideo(id: String)
        case youtubePlaylist
        case soundcloudTrack(URL)
        case soundcloudCollection
        case spotifyTrack(id: String)
        case spotifyCollection
        case other
    }

    /// Ob der Text wie ein Link aussieht.
    public static func looksLikeLink(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("www.") || lower.hasPrefix("youtu.be/")
            || lower.hasPrefix("music.youtube.com/") || lower.hasPrefix("youtube.com/")
            || lower.hasPrefix("soundcloud.com/") || lower.hasPrefix("m.soundcloud.com/")
            || lower.hasPrefix("open.spotify.com/") || lower.hasPrefix("spotify:")
    }

    /// Wandelt Text in eine URL um (ergänzt fehlendes „https://“).
    public static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"'")))
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        if trimmed.lowercased().hasPrefix("spotify:") {
            return URL(string: trimmed)
        }
        return URL(string: "https://" + trimmed)
    }

    /// Prüft eine YouTube-Video-ID (11 Zeichen aus A–Z, a–z, 0–9, „-“ und „_“).
    public static func isValidVideoID(_ id: String) -> Bool {
        id.count == 11 && id.unicodeScalars.allSatisfy { scalar in
            (scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)) || scalar == "-" || scalar == "_"
        }
    }

    public static func classify(_ url: URL) -> LinkKind {
        if url.scheme?.lowercased() == "spotify" {
            let parts = url.absoluteString.split(separator: ":").map(String.init)
            if parts.count >= 3, parts[1] == "track" { return .spotifyTrack(id: parts[2]) }
            return .spotifyCollection
        }
        guard let host = url.host?.lowercased() else { return .other }
        let path = url.path.split(separator: "/").map(String.init)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        if host == "youtu.be" {
            if let id = path.first, isValidVideoID(id) { return .youtubeVideo(id: id) }
            return .other
        }
        if host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com") {
            if let id = query.first(where: { $0.name == "v" })?.value, isValidVideoID(id) {
                return .youtubeVideo(id: id)
            }
            if path.count >= 2, ["shorts", "embed", "v", "live"].contains(path[0]), isValidVideoID(path[1]) {
                return .youtubeVideo(id: path[1])
            }
            if path.first == "playlist" || query.contains(where: { $0.name == "list" }) {
                return .youtubePlaylist
            }
            return .other
        }
        if host == "soundcloud.com" || host == "m.soundcloud.com" || host == "www.soundcloud.com" {
            let reserved: Set<String> = ["discover", "search", "you", "stream", "charts", "upload", "settings", "pages", "messages", "notifications"]
            guard let first = path.first, !reserved.contains(first) else { return .other }
            if path.count == 2, !["sets", "likes", "tracks", "albums", "reposts", "followers", "following", "popular-tracks", "comments"].contains(path[1]) {
                var components = URLComponents()
                components.scheme = "https"
                components.host = "soundcloud.com"
                components.path = "/" + path.joined(separator: "/")
                return components.url.map(LinkKind.soundcloudTrack) ?? .other
            }
            return .soundcloudCollection
        }
        if host == "on.soundcloud.com" {
            // Kurzlinks werden von SoundCloud selbst aufgelöst.
            return .soundcloudTrack(url)
        }
        if host == "open.spotify.com" {
            let filtered = path.filter { !$0.hasPrefix("intl-") }
            if filtered.count >= 2, filtered[0] == "track" { return .spotifyTrack(id: filtered[1]) }
            return .spotifyCollection
        }
        return .other
    }

    /// Macht aus einem Link einen (noch aufzulösenden) Eintrag.
    public static func entry(for url: URL) -> TransferEntry? {
        switch classify(url) {
        case .youtubeVideo(let id):
            return TransferEntry(title: "", artist: "", youtubeVideoID: id, link: url)
        case .soundcloudTrack(let trackURL):
            return TransferEntry(title: "", artist: "", link: trackURL)
        case .spotifyTrack:
            return TransferEntry(title: "", artist: "", link: url)
        default:
            return nil
        }
    }

    /// Hinweis für Links, die nicht einzeln übernommen werden können.
    public static func warning(for url: URL) -> String? {
        switch classify(url) {
        case .youtubePlaylist:
            return "YouTube-Playlists lassen sich nicht über einen Link auslesen. Nutze Google Takeout (siehe Anleitung) oder füge die einzelnen Video-Links ein."
        case .soundcloudCollection:
            return "SoundCloud gibt Playlists, Likes und Profile nicht über Links heraus. Füge die einzelnen Titel-Links ein oder nutze einen CSV-Export."
        case .spotifyCollection:
            return "Spotify-Playlists über „Mit Spotify verbinden“ oder den Spotify-Datenexport übernehmen."
        case .other:
            return "Link nicht erkannt: \(url.absoluteString)"
        default:
            return nil
        }
    }
}
