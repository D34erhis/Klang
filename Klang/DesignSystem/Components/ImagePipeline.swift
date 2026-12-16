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

        // Audius verteilt Cover auf viele Server. Antwortet einer nicht oder liefert kein Bild,
        // kommt dieselbe Datei von einem Ersatz-Server; bekannte Störungen werden zuletzt versucht.
        let mirrors = ArtworkMirrors.shared
        let primary = url.upgradedToHTTPS
        let alternatives = mirrors.alternatives(for: primary)
        let hasAlternatives = !alternatives.isEmpty
        let candidates = hasAlternatives && mirrors.isFailing(primary)
            ? alternatives + [primary]
            : [primary] + alternatives

        for candidate in candidates.prefix(4) {
            var request = URLRequest(url: candidate)
            request.setValue(HTTPClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            if hasAlternatives {
                // Lieber schnell zum nächsten Server wechseln als lange auf einen hängenden zu warten.
                request.timeoutInterval = 8
            }
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    if hasAlternatives { mirrors.markFailed(candidate) }
                    continue
                }
                guard let image = downsample(data: data, maxPixelSize: pixelSize) else {
                    if hasAlternatives { mirrors.markFailed(candidate) }
                    continue
                }
                if hasAlternatives { mirrors.markSucceeded(candidate) }
                return image
            } catch {
                if (error as? URLError)?.code == .cancelled || Task.isCancelled { return nil }
                if hasAlternatives { mirrors.markFailed(candidate) }
            }
        }
        return nil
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
