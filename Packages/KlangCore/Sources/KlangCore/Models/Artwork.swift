import Foundation

/// Cover-Bild in bis zu drei Auflösungen.
public struct Artwork: Codable, Hashable, Sendable {
    /// ca. 150 px
    public var small: URL?
    /// ca. 480 px
    public var medium: URL?
    /// ca. 1000 px
    public var large: URL?
    /// Ersatz-Server, die dieselben Pfade ausliefern (Audius „mirrors“, nur Schema und Host).
    public var mirrors: [URL]?

    public init(small: URL? = nil, medium: URL? = nil, large: URL? = nil, mirrors: [URL]? = nil) {
        self.small = small
        self.medium = medium
        self.large = large
        self.mirrors = mirrors?.isEmpty == true ? nil : mirrors
        ArtworkMirrors.shared.register(self)
    }

    /// Erzeugt ein Artwork aus einer einzelnen URL (für Quellen mit nur einer Bildgröße).
    public init?(single url: URL?) {
        guard let url else { return nil }
        self.init(small: url, medium: url, large: url)
    }

    /// Erzeugt ein Artwork aus String-URLs (leere/ungültige Werte werden ignoriert).
    public init?(small: String?, medium: String?, large: String?, mirrors: [String]? = nil) {
        let s = small.flatMap(URL.init(httpString:))
        let m = medium.flatMap(URL.init(httpString:))
        let l = large.flatMap(URL.init(httpString:))
        guard s != nil || m != nil || l != nil else { return nil }
        self.init(small: s, medium: m, large: l, mirrors: mirrors?.compactMap(URL.init(httpString:)))
    }

    private enum CodingKeys: String, CodingKey {
        case small, medium, large, mirrors
    }

    /// Gespeicherte Cover melden ihre Ersatz-Server beim Laden wieder an.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            small: try container.decodeIfPresent(URL.self, forKey: .small),
            medium: try container.decodeIfPresent(URL.self, forKey: .medium),
            large: try container.decodeIfPresent(URL.self, forKey: .large),
            mirrors: try container.decodeIfPresent([URL].self, forKey: .mirrors)
        )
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

/// Merkt sich Ersatz-Server für Cover. Audius liefert zu jedem Bild mehrere „mirrors“,
/// die dieselbe Datei ausliefern. Fällt ein Server aus, lädt die Bild-Pipeline von dort.
public final class ArtworkMirrors: @unchecked Sendable {
    public static let shared = ArtworkMirrors()

    /// So lange gilt ein Server nach einem Fehler als gestört (er wird dann zuletzt versucht).
    public static let failurePenalty: TimeInterval = 5 * 60

    private let lock = NSLock()
    private var originsByPath: [String: [URL]] = [:]
    private var failures: [String: Date] = [:]
    private let maxEntries = 20_000

    public init() {}

    /// Registriert die Ersatz-Server eines Covers für alle seine Größen.
    public func register(_ artwork: Artwork) {
        guard let mirrors = artwork.mirrors, !mirrors.isEmpty else { return }
        register(urls: [artwork.small, artwork.medium, artwork.large].compactMap { $0 }, mirrors: mirrors)
    }

    /// Registriert Ersatz-Server für einzelne Bild-URLs (z. B. Titelbilder von Künstler:innen).
    public func register(urls: [URL], mirrors: [URL]) {
        let origins = mirrors.compactMap(Self.origin(of:))
        guard !origins.isEmpty else { return }
        let paths = Set(urls.map(\.path).filter { !$0.isEmpty && $0 != "/" })
        guard !paths.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if originsByPath.count > maxEntries {
            originsByPath.removeAll(keepingCapacity: true)
        }
        for path in paths {
            originsByPath[path] = origins
        }
    }

    /// Dieselbe Datei auf den anderen Servern – gestörte Server zuletzt.
    public func alternatives(for url: URL, now: Date = Date()) -> [URL] {
        guard let own = Self.origin(of: url) else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard let origins = originsByPath[url.path] else { return [] }
        let others = origins.filter { Self.key($0) != Self.key(own) }
        let healthy = others.filter { !isFailingLocked(origin: $0, now: now) }
        let failing = others.filter { isFailingLocked(origin: $0, now: now) }
        return (healthy + failing).compactMap { Self.replacingOrigin(of: url, with: $0) }
    }

    /// Ist der Server der URL gerade als gestört bekannt?
    public func isFailing(_ url: URL, now: Date = Date()) -> Bool {
        guard let origin = Self.origin(of: url) else { return false }
        lock.lock()
        defer { lock.unlock() }
        return isFailingLocked(origin: origin, now: now)
    }

    public func markFailed(_ url: URL, at date: Date = Date()) {
        guard let origin = Self.origin(of: url) else { return }
        lock.lock()
        defer { lock.unlock() }
        failures[Self.key(origin)] = date
    }

    public func markSucceeded(_ url: URL) {
        guard let origin = Self.origin(of: url) else { return }
        lock.lock()
        defer { lock.unlock() }
        failures[Self.key(origin)] = nil
    }

    /// Erwartet, dass `lock` gehalten wird.
    private func isFailingLocked(origin: URL, now: Date) -> Bool {
        guard let date = failures[Self.key(origin)] else { return false }
        return now.timeIntervalSince(date) < Self.failurePenalty
    }

    /// Schema, Host und Port einer URL.
    static func origin(of url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = url.port
        return components.url
    }

    private static func key(_ origin: URL) -> String {
        origin.absoluteString.lowercased()
    }

    static func replacingOrigin(of url: URL, with origin: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = origin.scheme
        components.host = origin.host
        components.port = origin.port
        return components.url
    }
}
