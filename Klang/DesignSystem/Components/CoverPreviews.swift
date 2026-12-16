import SwiftUI
import UIKit
import KlangCore

// MARK: - Farben aus Covern

/// Zwischenspeicher für Farben, die aus Covern gewonnen werden (farbige Kartenfüße, Hintergründe).
final class ArtworkColorCache: @unchecked Sendable {
    static let shared = ArtworkColorCache()

    private let lock = NSLock()
    private var palettes: [URL: ArtworkPalette] = [:]

    func cached(for url: URL) -> ArtworkPalette? {
        lock.withLock { palettes[url] }
    }

    /// Analysiert das Cover in kleiner Auflösung (schnell, das Bild liegt meist schon im Cache).
    func palette(for url: URL) async -> ArtworkPalette? {
        if let cached = cached(for: url) {
            return cached
        }
        guard let image = await ImagePipeline.shared.image(for: url, pointSize: 40) else { return nil }
        let palette = await ArtworkPalette.extract(from: image)
        lock.withLock {
            if palettes.count > 500 {
                palettes.removeAll()
            }
            palettes[url] = palette
        }
        return palette
    }
}

// MARK: - Cover-Vorschauen

/// Sammlungen ohne eigenes Cover, deren Bild aus den enthaltenen Titeln entsteht.
enum CoverPreviewKey: Hashable, Sendable {
    case mix(SmartMix)
    case station(StationSeed)
    case genre(Genre)
    case mood(Mood)

    /// Genre-Sender und Genre-Kachel (bzw. Stimmung) teilen sich dieselben Cover.
    var storageKey: String {
        switch self {
        case .mix(let mix): return "mix:\(mix.rawValue)"
        case .genre(let genre): return "genre:\(genre.id)"
        case .mood(let mood): return "mood:\(mood.id)"
        case .station(let seed):
            switch seed {
            case .genre(let genre): return "genre:\(genre.id)"
            case .mood(let mood): return "mood:\(mood.id)"
            case .trending: return "trending"
            case .artist(let artist): return "artist:\(artist.id)"
            case .track(let track): return "track:\(track.id)"
            }
        }
    }

    /// Hängt von der eigenen Mediathek ab (und muss nach Änderungen neu entstehen).
    var dependsOnLibrary: Bool {
        if case .mix = self { return true }
        return false
    }

    /// Für alle gleich (Genres, Stimmungen, Hits) und darf auf dem Gerät gespeichert werden.
    var isShareable: Bool {
        CoverPreviewKey.isShareable(storageKey: storageKey)
    }

    static func isShareable(storageKey: String) -> Bool {
        storageKey.hasPrefix("genre:") || storageKey.hasPrefix("mood:") || storageKey == "trending"
    }
}

/// Bis zu vier Cover und die bekanntesten Namen einer Sammlung.
struct CoverPreview: Codable, Equatable, Sendable {
    var artworks: [Artwork]
    var artistNames: [String]
    var createdAt: Date

    /// „Mit A, B und C“ (wie die Beschreibungen der Top-Tipps in Apple Music).
    var featuring: String? {
        let names = Array(artistNames.prefix(3))
        switch names.count {
        case 0: return nil
        case 1: return "Mit \(names[0])"
        case 2: return "Mit \(names[0]) und \(names[1])"
        default:
            let tail = artistNames.count > 3 ? " und mehr" : ""
            if tail.isEmpty {
                return "Mit \(names[0]), \(names[1]) und \(names[2])"
            }
            return "Mit \(names[0]), \(names[1]), \(names[2])\(tail)"
        }
    }

    /// Nimmt die ersten unterschiedlichen Cover und Namen aus einer Titelliste.
    static func from(_ tracks: [Track]) -> CoverPreview? {
        // Erst ein Cover je Künstler:in (sonst zeigt die Collage oft viermal dasselbe Bild),
        // dann mit weiteren verschiedenen Covern auffüllen.
        var seenArtwork = Set<URL>()
        var seenArtists = Set<String>()
        var artworks: [Artwork] = []
        for pass in 0..<2 where artworks.count < 4 {
            for track in tracks {
                guard artworks.count < 4, let artwork = track.artwork, let key = artwork.best, !seenArtwork.contains(key) else { continue }
                let artist = (track.artistID ?? track.artistName).lowercased()
                if pass == 0 && seenArtists.contains(artist) { continue }
                seenArtwork.insert(key)
                seenArtists.insert(artist)
                artworks.append(artwork)
            }
        }

        var seenNames = Set<String>()
        var names: [String] = []
        for track in tracks where names.count < 4 {
            let name = track.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, seenNames.insert(name.lowercased()).inserted {
                names.append(name)
            }
        }
        guard !artworks.isEmpty || !names.isEmpty else { return nil }
        return CoverPreview(artworks: artworks, artistNames: names, createdAt: Date())
    }
}

/// Lädt und speichert Cover-Vorschauen. Genres, Stimmungen und Hits werden auf dem Gerät
/// gespeichert, damit Kacheln beim nächsten Start sofort ihr Bild zeigen; nach einem Tag
/// wird im Hintergrund aktualisiert (bis dahin bleibt das alte Bild sichtbar).
final class CoverPreviewStore: @unchecked Sendable {
    static let shared = CoverPreviewStore()

    private static let defaultsKey = "klang.coverPreviews"
    private static let shareableLifetime: TimeInterval = 24 * 3600
    private static let libraryLifetime: TimeInterval = 2 * 60
    private static let retryDelay: TimeInterval = 60

    private let lock = NSLock()
    private var memory: [String: CoverPreview] = [:]
    private var inFlight: [String: Task<CoverPreview?, Never>] = [:]
    private var lastFailure: [String: Date] = [:]
    private var saveScheduled = false

    init() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let stored = try? JSONDecoder().decode([String: CoverPreview].self, from: data) else { return }
        let cutoff = Date().addingTimeInterval(-14 * 24 * 3600)
        memory = stored.filter { $0.value.createdAt > cutoff }
    }

    /// Sofort verfügbare Vorschau (auch wenn sie schon etwas älter ist).
    func cached(_ key: CoverPreviewKey) -> CoverPreview? {
        lock.withLock { memory[key.storageKey] }
    }

    /// Liefert eine aktuelle Vorschau; parallele Anfragen für dieselbe Sammlung werden zusammengefasst.
    func preview(for key: CoverPreviewKey, library: LibraryStore) async -> CoverPreview? {
        let storageKey = key.storageKey
        let lifetime = key.dependsOnLibrary ? Self.libraryLifetime : Self.shareableLifetime
        let now = Date()
        let task: Task<CoverPreview?, Never>? = lock.withLock {
            if let existing = memory[storageKey], now.timeIntervalSince(existing.createdAt) < lifetime {
                return nil
            }
            if let failure = lastFailure[storageKey], now.timeIntervalSince(failure) < Self.retryDelay {
                return nil
            }
            if let running = inFlight[storageKey] {
                return running
            }
            let created = Task {
                await CoverPreviewStore.load(key, library: library)
            }
            inFlight[storageKey] = created
            return created
        }
        guard let task else {
            return cached(key)
        }
        let loaded = await task.value
        let shouldSave: Bool = lock.withLock {
            inFlight[storageKey] = nil
            guard let loaded else {
                lastFailure[storageKey] = Date()
                return false
            }
            lastFailure[storageKey] = nil
            memory[storageKey] = loaded
            guard key.isShareable, !saveScheduled else { return false }
            saveScheduled = true
            return true
        }
        if shouldSave {
            scheduleSave()
        }
        return loaded ?? cached(key)
    }

    /// Vergisst Vorschauen, die aus der eigenen Mediathek entstehen (z. B. nach dem Zurücksetzen).
    func removeLibraryPreviews() {
        lock.withLock {
            memory = memory.filter { CoverPreviewKey.isShareable(storageKey: $0.key) }
        }
    }

    private func scheduleSave() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
            let snapshot: [String: CoverPreview] = lock.withLock {
                saveScheduled = false
                return memory.filter { CoverPreviewKey.isShareable(storageKey: $0.key) }
            }
            if let data = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(data, forKey: Self.defaultsKey)
            }
        }
    }

    private static func load(_ key: CoverPreviewKey, library: LibraryStore) async -> CoverPreview? {
        let catalog = MusicCatalog.shared
        switch key {
        case .mix(let mix):
            let tracks = await library.smartMixTracks(mix, catalog: catalog)
            return CoverPreview.from(tracks)
        case .genre(let genre):
            return await genrePreview(genre, catalog: catalog)
        case .mood(let mood):
            return await moodPreview(mood, catalog: catalog)
        case .station(let seed):
            switch seed {
            case .genre(let genre):
                return await genrePreview(genre, catalog: catalog)
            case .mood(let mood):
                return await moodPreview(mood, catalog: catalog)
            case .trending:
                // Gleiche Anfrage wie „Angesagte Songs“ – kommt meist aus dem Cache.
                let tracks = (try? await catalog.trendingTracks(limit: 40)) ?? []
                return CoverPreview.from(tracks)
            case .track(let track):
                return CoverPreview.from([track])
            case .artist(let artist):
                if let artwork = artist.artwork ?? Artwork(single: artist.coverImage) {
                    return CoverPreview(artworks: [artwork], artistNames: [artist.name], createdAt: Date())
                }
                guard let detail = try? await catalog.artistDetail(for: artist) else { return nil }
                if let artwork = detail.artist.artwork ?? Artwork(single: detail.artist.coverImage) {
                    return CoverPreview(artworks: [artwork], artistNames: [artist.name], createdAt: Date())
                }
                return CoverPreview.from(detail.topTracks)
            }
        }
    }

    private static func genrePreview(_ genre: Genre, catalog: MusicCatalog) async -> CoverPreview? {
        guard let audiusGenre = genre.audiusGenre else { return nil }
        // Gleiche Anfrage wie „Mehr <Genre>“ auf „Jetzt hören“.
        let tracks = (try? await catalog.trendingTracks(genre: audiusGenre, time: .month, limit: 30)) ?? []
        return CoverPreview.from(tracks)
    }

    private static func moodPreview(_ mood: Mood, catalog: MusicCatalog) async -> CoverPreview? {
        // Eine einzelne, leichte Anfrage pro Kachel (die Stimmungsseite lädt später ausführlicher).
        let tracks = (try? await catalog.audius.searchTracks(
            query: mood.query ?? "",
            genre: mood.audiusGenres.first,
            mood: mood.audiusMoods.first,
            sort: .popular,
            limit: 12
        )) ?? []
        return CoverPreview.from(tracks)
    }
}

/// Liest die Vorschau einer Sammlung und aktualisiert die Ansicht, sobald sie geladen ist.
struct CoverPreviewReader<Content: View>: View {
    let key: CoverPreviewKey
    let content: (CoverPreview?) -> Content

    @Environment(LibraryStore.self) private var library
    @State private var preview: CoverPreview?

    init(_ key: CoverPreviewKey, @ViewBuilder content: @escaping (CoverPreview?) -> Content) {
        self.key = key
        self.content = content
        _preview = State(initialValue: CoverPreviewStore.shared.cached(key))
    }

    var body: some View {
        let revision = key.dependsOnLibrary ? library.revision : 0
        content(preview)
            .task(id: "\(key.storageKey)|\(revision)") {
                let loaded = await CoverPreviewStore.shared.preview(for: key, library: library)
                guard !Task.isCancelled, let loaded, loaded != preview else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    preview = loaded
                }
            }
    }
}

// MARK: - Bausteine

/// Lädt ein Bild über die ImagePipeline; zeigt nichts, solange es fehlt (für Hintergründe).
struct PipelineImage: View {
    let url: URL?
    var pointSize: CGFloat

    @State private var image: UIImage?

    init(url: URL?, pointSize: CGFloat) {
        self.url = url
        self.pointSize = pointSize
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cachedImage(for: $0, pointSize: pointSize) })
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else {
                    image = nil
                    return
                }
                if let cached = ImagePipeline.shared.cachedImage(for: url, pointSize: pointSize) {
                    image = cached
                    return
                }
                let loaded = await ImagePipeline.shared.image(for: url, pointSize: pointSize)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    image = loaded
                }
            }
    }
}

/// Bis zu vier Cover als Raster – wie Playlists ohne eigenes Bild in Apple Music.
/// Mit weniger als vier Covern wird das erste groß gezeigt.
struct ArtworkMosaic: View {
    let artworks: [Artwork]
    var pointSize: CGFloat = KlangMetrics.cardWidth
    var placeholderSymbol = "music.note.list"

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if artworks.count >= 4 {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            tile(artworks[0])
                            tile(artworks[1])
                        }
                        GridRow {
                            tile(artworks[2])
                            tile(artworks[3])
                        }
                    }
                } else if let first = artworks.first {
                    ArtworkImage(
                        url: first.url(forPointSize: Double(pointSize)),
                        pointSize: pointSize,
                        cornerRadius: 0,
                        aspectRatio: nil,
                        placeholderSymbol: placeholderSymbol
                    )
                } else {
                    ArtworkPlaceholder(symbol: placeholderSymbol)
                }
            }
            .clipped()
    }

    private func tile(_ artwork: Artwork) -> some View {
        ArtworkImage(
            url: artwork.url(forPointSize: Double(pointSize / 2)),
            pointSize: pointSize / 2,
            cornerRadius: 0,
            placeholderSymbol: placeholderSymbol
        )
    }
}

/// Cover eines automatischen Mixes: Collage aus den enthaltenen Titeln.
struct SmartMixCover: View {
    let mix: SmartMix
    var pointSize: CGFloat = KlangMetrics.cardWidth
    var cornerRadius: CGFloat = KlangMetrics.cardCorner

    var body: some View {
        CoverPreviewReader(.mix(mix)) { preview in
            ArtworkMosaic(artworks: preview?.artworks ?? [], pointSize: pointSize)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        }
        .accessibilityHidden(true)
    }
}

/// Cover eines Endlos-Senders: Collage aus passenden Titeln mit kleinem Sender-Zeichen.
struct StationSeedCover: View {
    let seed: StationSeed
    var pointSize: CGFloat = KlangMetrics.cardWidth
    var cornerRadius: CGFloat = KlangMetrics.cardCorner

    var body: some View {
        CoverPreviewReader(.station(seed)) { preview in
            ArtworkMosaic(artworks: preview?.artworks ?? [], pointSize: pointSize, placeholderSymbol: "dot.radiowaves.left.and.right")
                .overlay(alignment: .bottomLeading) {
                    if pointSize >= 80 {
                        StationBadge()
                            .padding(pointSize * 0.05)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        }
        .accessibilityHidden(true)
    }
}

/// Kleines Zeichen „Sender“ auf Covern von Endlos-Sendern.
struct StationBadge: View {
    var body: some View {
        Image(systemName: "dot.radiowaves.left.and.right")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(6)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Kategorie-Kachel mit echtem Cover und Titel (wie „Kategorien durchsuchen“ in Apple Music).
/// Bis das Bild geladen ist (oder ohne Internet) zeigt sie eine ruhige Grundfarbe.
struct CategoryTile: View {
    let title: String
    let key: CoverPreviewKey
    let baseColor: Color
    var height: CGFloat = 110

    var body: some View {
        CoverPreviewReader(key) { preview in
            ZStack(alignment: .bottomLeading) {
                baseColor
                PipelineImage(url: preview?.artworks.first?.url(forPointSize: 220), pointSize: 220)
                LinearGradient(
                    colors: [.black.opacity(0), .black.opacity(0.62)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                Text(title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .padding(12)
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

/// Große Karte für „Top-Tipps für dich“: Collage oben, Fuß in der Farbe des Covers
/// mit Titel und Beschreibung (Aufbau wie die Top-Tipps in Apple Music).
struct TopPickCard: View {
    let caption: String
    let title: String
    let description: String
    let artworks: [Artwork]
    var isStation = false
    let action: () -> Void

    @State private var footerColor: Color?

    init(caption: String, title: String, description: String, artworks: [Artwork], isStation: Bool = false, action: @escaping () -> Void) {
        self.caption = caption
        self.title = title
        self.description = description
        self.artworks = artworks
        self.isStation = isStation
        self.action = action
        let url = artworks.first?.url(forPointSize: 40)
        _footerColor = State(initialValue: url.flatMap { ArtworkColorCache.shared.cached(for: $0)?.colors.first?.color })
    }

    private var colorURL: URL? {
        artworks.first?.url(forPointSize: 40)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(caption)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 0) {
                    ArtworkMosaic(artworks: artworks, pointSize: 260, placeholderSymbol: isStation ? "dot.radiowaves.left.and.right" : "music.note.list")
                        .overlay(alignment: .bottomLeading) {
                            if isStation {
                                StationBadge()
                                    .padding(10)
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2, reservesSpace: true)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 11)
                    .padding(.bottom, 13)
                    .background(footerColor ?? Color(white: 0.24))
                }
                .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.pressable)
        .task(id: colorURL) {
            guard let url = colorURL, let palette = await ArtworkColorCache.shared.palette(for: url) else { return }
            guard !Task.isCancelled, let color = palette.colors.first?.color else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                footerColor = color
            }
        }
    }
}

/// Platzhalter für Künstler:innen ohne Foto: Initialen auf grauem Verlauf (wie in Apple-Apps).
struct ArtistMonogram: View {
    let name: String

    private var initials: String {
        let words = name.split { $0.isWhitespace || $0 == "-" || $0 == "_" }.prefix(2)
        let letters = words.compactMap { $0.first.map(String.init) }.joined()
        return letters.isEmpty ? "♪" : letters.uppercased()
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                LinearGradient(colors: [Color(white: 0.68), Color(white: 0.5)], startPoint: .top, endPoint: .bottom)
                Text(initials)
                    .font(.system(size: max(side * 0.36, 12), weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }
}
