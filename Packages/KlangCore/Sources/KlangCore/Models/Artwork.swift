import Foundation

/// Cover-Bild in bis zu drei Auflösungen.
public struct Artwork: Codable, Hashable, Sendable {
    /// ca. 150 px
    public var small: URL?
    /// ca. 480 px
    public var medium: URL?
    /// ca. 1000 px
    public var large: URL?

    public init(small: URL? = nil, medium: URL? = nil, large: URL? = nil) {
        self.small = small
        self.medium = medium
        self.large = large
    }

    /// Erzeugt ein Artwork aus einer einzelnen URL (für Quellen mit nur einer Bildgröße).
    public init?(single url: URL?) {
        guard let url else { return nil }
        self.init(small: url, medium: url, large: url)
    }

    /// Erzeugt ein Artwork aus String-URLs (leere/ungültige Werte werden ignoriert).
    public init?(small: String?, medium: String?, large: String?) {
        let s = small.flatMap(URL.init(httpString:))
        let m = medium.flatMap(URL.init(httpString:))
        let l = large.flatMap(URL.init(httpString:))
        guard s != nil || m != nil || l != nil else { return nil }
        self.init(small: s, medium: m, large: l)
    }

    public var isEmpty: Bool { small == nil && medium == nil && large == nil }

    /// Beste verfügbare Auflösung.
    public var best: URL? { large ?? medium ?? small }

    /// Liefert die passendste URL für eine Darstellungsgröße in Punkten.
    /// - Parameters:
    ///   - pointSize: Kantenlänge in Punkten
    ///   - scale: Bildschirm-Skalierung (iPhone 15: 3)
    public func url(forPointSize pointSize: Double, scale: Double = 3) -> URL? {
        let pixels = pointSize * scale
        if pixels <= 170 {
            return small ?? medium ?? large
        }
        if pixels <= 520 {
            return medium ?? large ?? small
        }
        return large ?? medium ?? small
    }
}

extension URL {
    /// Erzeugt eine URL nur für nicht-leere http(s)-Strings.
    public init?(httpString: String) {
        let trimmed = httpString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.lowercased().hasPrefix("http"),
              let url = URL(string: trimmed) else { return nil }
        self = url
    }

    /// Wandelt http:// in https:// um (für Bild-URLs wegen App Transport Security).
    public var upgradedToHTTPS: URL {
        guard scheme?.lowercased() == "http",
              var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.scheme = "https"
        return components.url ?? self
    }
}
