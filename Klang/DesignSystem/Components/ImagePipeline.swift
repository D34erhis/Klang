import UIKit
import ImageIO
import KlangCore

/// Lädt, verkleinert und cached Cover-Bilder.
///
/// * Speicher-Cache (NSCache) für sofortige Anzeige
/// * Festplatten-Cache über `URLCache` (400 MB) – Cover werden nur einmal geladen
/// * Downsampling mit ImageIO, damit große Cover wenig Arbeitsspeicher belegen
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memoryCache = NSCache<NSString, UIImage>()
    private let session: URLSession
    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        memoryCache.totalCostLimit = 96 * 1024 * 1024
        memoryCache.countLimit = 500
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 400 * 1024 * 1024,
            directory: FileLocations.imageCache
        )
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: configuration)
    }

    /// Größenstufe in Pixeln (iPhone-15-Bildschirm mit Faktor 3).
    static func bucket(for pointSize: CGFloat) -> Int {
        let pixels = Int(pointSize * 3)
        for size in [120, 240, 420, 640, 1000] where pixels <= size {
            return size
        }
        return 1400
    }

    private static func key(_ url: URL, _ pixelSize: Int) -> NSString {
        "\(url.absoluteString)#\(pixelSize)" as NSString
    }

    /// Synchron aus dem Speicher-Cache (für sofortige Anzeige ohne Flackern).
    func cachedImage(for url: URL, pointSize: CGFloat) -> UIImage? {
        memoryCache.object(forKey: Self.key(url, Self.bucket(for: pointSize)))
    }

    /// Lädt ein Bild (dedupliziert parallele Anfragen).
    func image(for url: URL, pointSize: CGFloat) async -> UIImage? {
        let pixelSize = Self.bucket(for: pointSize)
        let cacheKey = Self.key(url, pixelSize)
        if let cached = memoryCache.object(forKey: cacheKey) {
            return cached
        }

        let requestKey = cacheKey as String
        let session = self.session
        // `withLock` statt lock()/unlock(): in async-Funktionen ist nur die Variante mit Closure erlaubt.
        let task: Task<UIImage?, Never> = lock.withLock {
            if let existing = inFlight[requestKey] {
                return existing
            }
            let created = Task.detached(priority: .userInitiated) {
                await ImagePipeline.load(url: url, pixelSize: pixelSize, session: session)
            }
            inFlight[requestKey] = created
            return created
        }

        let image = await task.value

        lock.withLock {
            inFlight[requestKey] = nil
        }

        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            memoryCache.setObject(image, forKey: cacheKey, cost: cost)
        }
        return image
    }

    /// Lädt das Bild in voller Player-Größe (für Sperrbildschirm & Farbanalyse).
    func largeImage(for url: URL) async -> UIImage? {
        await image(for: url, pointSize: 400)
    }

    private static func load(url: URL, pixelSize: Int, session: URLSession) async -> UIImage? {
        if let fileURL = FileLocations.resolveLocalArtwork(url) ?? (url.isFileURL ? url : nil) {
            guard let data = try? Data(contentsOf: fileURL) else { return nil }
            return downsample(data: data, maxPixelSize: pixelSize)
        }

        // Audius verteilt Cover auf viele Server und nennt Ersatz-Server mit derselben Datei.
        let mirrors = ArtworkMirrors.shared
        let primary = url.upgradedToHTTPS
        let alternatives = mirrors.alternatives(for: primary)
        guard !alternatives.isEmpty else {
            return await fetch(primary, pixelSize: pixelSize, session: session, timeout: nil)
        }
        // Bekannte Störungen zuletzt; höchstens vier Server je Bild.
        let candidates = Array((mirrors.isFailing(primary) ? alternatives + [primary] : [primary] + alternatives).prefix(4))
        return await firstImage(
            from: candidates,
            hedgeDelay: hedgeDelay,
            attempt: { candidate in await fetch(candidate, pixelSize: pixelSize, session: session, timeout: 8) },
            failed: { mirrors.markFailed($0) },
            succeeded: { winner, overtaken in
                mirrors.markSucceeded(winner)
                overtaken.forEach { mirrors.markFailed($0) }
            }
        )
    }

    /// Wartezeit, bis parallel beim nächsten Server angefragt wird.
    static let hedgeDelay: UInt64 = 2_500_000_000

    private static func fetch(_ url: URL, pixelSize: Int, session: URLSession, timeout: TimeInterval?) async -> UIImage? {
        var request = URLRequest(url: url)
        request.setValue(HTTPClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        if let timeout {
            request.timeoutInterval = timeout
        }
        guard let (data, response) = try? await session.data(for: request) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return nil
        }
        return downsample(data: data, maxPixelSize: pixelSize)
    }

    private enum RaceEvent: @unchecked Sendable {
        case finished(index: Int, image: UIImage?)
        case hedge(generation: Int)
    }

    /// Fragt die Server der Reihe nach an. Scheitert einer, kommt sofort der nächste dran;
    /// antwortet einer nicht innerhalb von `hedgeDelay`, läuft der nächste parallel.
    /// Das erste gültige Bild gewinnt, die übrigen Anfragen werden abgebrochen.
    /// Überholte (zu langsame) Server meldet `succeeded`, damit sie vorerst zuletzt drankommen.
    static func firstImage(
        from candidates: [URL],
        hedgeDelay: UInt64,
        attempt: @escaping @Sendable (URL) async -> UIImage?,
        failed: (URL) -> Void,
        succeeded: (_ winner: URL, _ overtaken: [URL]) -> Void
    ) async -> UIImage? {
        guard !candidates.isEmpty else { return nil }
        return await withTaskGroup(of: RaceEvent.self, returning: UIImage?.self) { group in
            var nextIndex = 0
            var running = Set<Int>()
            var generation = 0

            func startNext() {
                guard nextIndex < candidates.count else { return }
                let index = nextIndex
                let url = candidates[index]
                nextIndex += 1
                running.insert(index)
                group.addTask {
                    .finished(index: index, image: await attempt(url))
                }
                generation += 1
                if nextIndex < candidates.count {
                    let current = generation
                    group.addTask {
                        try? await Task.sleep(nanoseconds: hedgeDelay)
                        return .hedge(generation: current)
                    }
                }
            }

            startNext()
            while let event = await group.next() {
                switch event {
                case .finished(let index, let image?):
                    let overtaken = running.filter { $0 < index }.sorted().map { candidates[$0] }
                    succeeded(candidates[index], overtaken)
                    group.cancelAll()
                    return image
                case .finished(let index, nil):
                    running.remove(index)
                    failed(candidates[index])
                    if nextIndex < candidates.count {
                        startNext()
                    } else if running.isEmpty {
                        group.cancelAll()
                        return nil
                    }
                case .hedge(let firedGeneration):
                    if firedGeneration == generation {
                        startNext()
                    }
                }
            }
            return nil
        }
    }

    static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    func clearDiskCache() {
        session.configuration.urlCache?.removeAllCachedResponses()
        memoryCache.removeAllObjects()
    }

    var diskUsage: Int64 {
        Int64(session.configuration.urlCache?.currentDiskUsage ?? 0)
    }
}
