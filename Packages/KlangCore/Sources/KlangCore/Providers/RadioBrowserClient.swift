import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - DTOs

struct RadioStationDTO: Decodable {
    let stationuuid: String
    let name: String?
    let url: String?
    let urlResolved: String?
    let homepage: String?
    let favicon: String?
    let tags: String?
    let country: String?
    let countrycode: String?
    let language: String?
    let codec: String?
    let bitrate: FlexibleInt?
    let hls: FlexibleInt?
    let votes: FlexibleInt?
    let clickcount: FlexibleInt?
    let lastcheckok: FlexibleInt?

    enum CodingKeys: String, CodingKey {
        case stationuuid, name, url, homepage, favicon, tags, country, countrycode, language, codec, bitrate, hls, votes, clickcount, lastcheckok
        case urlResolved = "url_resolved"
    }
}

struct RadioTagDTO: Decodable {
    let name: String
    let stationcount: FlexibleInt?
}

struct RadioServerDTO: Decodable {
    let name: String
}

// MARK: - Client

/// Client für das offene Radio-Browser-Verzeichnis (https://www.radio-browser.info).
public final class RadioBrowserClient: @unchecked Sendable {
    public enum Order: String, Sendable {
        case clickCount = "clickcount"
        case votes
        case name
        case trend = "clicktrend"
    }

    /// Von AVPlayer unterstützte Formate.
    static let supportedCodecs: Set<String> = ["MP3", "AAC", "AAC+", "HE-AAC", "AACP"]

    private let http: HTTPClient
    private let lock = NSLock()
    private var resolvedHost: String?
    private static let fallbackHosts = [
        "de1.api.radio-browser.info",
        "de2.api.radio-browser.info",
        "fi1.api.radio-browser.info",
        "nl1.api.radio-browser.info"
    ]

    public init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    // MARK: Server discovery

    private func host() async -> String {
        if let cached = lock.synchronized({ resolvedHost }) { return cached }
        var candidates: [String] = []
        if let url = URL(string: "https://all.api.radio-browser.info/json/servers"),
           let servers = try? await http.decode([RadioServerDTO].self, from: url) {
            candidates = Array(Set(servers.map(\.name))).filter { !$0.isEmpty }
        }
        let chosen = candidates.randomElement() ?? Self.fallbackHosts[0]
        lock.synchronized { resolvedHost = chosen }
        return chosen
    }

    private func resetHost() {
        lock.synchronized { resolvedHost = nil }
    }

    private func request<T: Decodable>(_ path: String, _ query: [(String, String?)] = []) async throws -> T {
        let host = await host()
        do {
            let url = try URL.build("https://\(host)", path: path, query: query)
            return try await http.decode(T.self, from: url)
        } catch let error as KlangError where !error.isCancellation {
            // Anderen Server probieren
            resetHost()
            let fallback = Self.fallbackHosts.first { $0 != host } ?? Self.fallbackHosts[0]
            let url = try URL.build("https://\(fallback)", path: path, query: query)
            return try await http.decode(T.self, from: url)
        }
    }

    // MARK: Stations

    /// Allgemeine Sendersuche.
    public func searchStations(
        name: String? = nil,
        tag: String? = nil,
        countryCode: String? = nil,
        language: String? = nil,
        order: Order = .clickCount,
        limit: Int = 40,
        offset: Int = 0
    ) async throws -> [RadioStation] {
        let items: [Lossy<RadioStationDTO>] = try await request("/json/stations/search", [
            ("name", name),
            ("tag", tag),
            ("countrycode", countryCode),
            ("language", language),
            ("order", order.rawValue),
            ("reverse", order == .name ? "false" : "true"),
            ("hidebroken", "true"),
            // Mehr laden, da nicht unterstützte Codecs gefiltert werden
            ("limit", String(Int(Double(limit) * 1.5))),
            ("offset", String(offset))
        ])
        return Array(Self.map(items.unwrapped()).prefix(limit))
    }

    /// Beliebteste Sender eines Landes (ISO-Code, z. B. „DE“).
    public func topStations(countryCode: String, limit: Int = 30) async throws -> [RadioStation] {
        try await searchStations(countryCode: countryCode, order: .clickCount, limit: limit)
    }

    /// Weltweit beliebteste Sender nach Stimmen.
    public func topVotedStations(limit: Int = 30) async throws -> [RadioStation] {
        let items: [Lossy<RadioStationDTO>] = try await request("/json/stations/topvote/\(Int(Double(limit) * 1.5))", [("hidebroken", "true")])
        return Array(Self.map(items.unwrapped()).prefix(limit))
    }

    /// Weltweit aktuell meistgehörte Sender.
    public func topClickedStations(limit: Int = 30) async throws -> [RadioStation] {
        let items: [Lossy<RadioStationDTO>] = try await request("/json/stations/topclick/\(Int(Double(limit) * 1.5))", [("hidebroken", "true")])
        return Array(Self.map(items.unwrapped()).prefix(limit))
    }

    /// Sender zu einem Schlagwort (Genre).
    public func stations(tag: String, countryCode: String? = nil, limit: Int = 30) async throws -> [RadioStation] {
        try await searchStations(tag: tag, countryCode: countryCode, order: .votes, limit: limit)
    }

    /// Meldet dem Verzeichnis eine Wiedergabe (anonym, empfohlen von Radio Browser).
    public func registerClick(stationUUID: String) async {
        let _: [String: FlexibleString]? = try? await request("/json/url/\(URL.encodePathComponent(stationUUID))")
    }

    /// Beliebte Schlagwörter.
    public func popularTags(limit: Int = 40) async throws -> [String] {
        let items: [Lossy<RadioTagDTO>] = try await request("/json/tags", [
            ("order", "stationcount"),
            ("reverse", "true"),
            ("hidebroken", "true"),
            ("limit", String(limit))
        ])
        return items.unwrapped().map(\.name).filter { !$0.isEmpty }
    }

    // MARK: Mapping

    static func map(_ dtos: [RadioStationDTO]) -> [RadioStation] {
        dtos.compactMap(mapStation).uniqued(by: { $0.name.normalizedForSearch + "|" + ($0.countryCode ?? "") })
    }

    static func mapStation(_ dto: RadioStationDTO) -> RadioStation? {
        guard let name = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        if dto.lastcheckok?.value == 0 { return nil }
        let rawURL = (dto.urlResolved?.isEmpty == false ? dto.urlResolved : dto.url) ?? ""
        guard let streamURL = URL(httpString: rawURL) else { return nil }
        let codec = dto.codec?.uppercased() ?? ""
        let isHLS = dto.hls?.value == 1 || rawURL.lowercased().contains(".m3u8")
        if !isHLS && !supportedCodecs.contains(codec) { return nil }
        let tags = (dto.tags ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count < 25 }
        return RadioStation(
            uuid: dto.stationuuid,
            name: name,
            streamURL: streamURL,
            homepage: dto.homepage.flatMap(URL.init(httpString:)),
            faviconURL: dto.favicon.flatMap(URL.init(httpString:)),
            tags: Array(tags.prefix(6)),
            country: dto.country?.isEmpty == false ? dto.country : nil,
            countryCode: dto.countrycode?.isEmpty == false ? dto.countrycode : nil,
            language: dto.language?.isEmpty == false ? dto.language : nil,
            codec: codec.isEmpty ? nil : codec,
            bitrate: dto.bitrate?.value,
            isHLS: isHLS,
            votes: dto.votes?.value,
            clickCount: dto.clickcount?.value
        )
    }
}

extension NSLock {
    /// Führt einen Block unter dem Lock aus.
    func synchronized<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
