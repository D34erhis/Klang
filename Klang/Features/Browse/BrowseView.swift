import SwiftUI
import KlangCore

/// Hervorgehobenes Element im Karussell von „Entdecken“.
enum BrowseHeroItem: Identifiable {
    case playlist(Playlist)
    case album(Album)

    var id: String {
        switch self {
        case .playlist(let playlist): return "p|\(playlist.id)"
        case .album(let album): return "a|\(album.id)"
        }
    }

    var caption: String {
        switch self {
        case .playlist: return "Angesagte Playlist"
        case .album(let album): return album.kind == .album ? "Beliebtes Album" : "Neu: \(album.kind.displayName)"
        }
    }

    var title: String {
        switch self {
        case .playlist(let playlist): return playlist.title
        case .album(let album): return album.title
        }
    }

    var subtitle: String {
        switch self {
        case .playlist(let playlist): return playlist.curatorName
        case .album(let album): return album.artistName
        }
    }

    var artworkURL: URL? {
        switch self {
        case .playlist(let playlist): return playlist.artwork?.url(forPointSize: 220)
        case .album(let album): return album.artwork?.url(forPointSize: 220)
        }
    }

    var route: Route {
        switch self {
        case .playlist(let playlist): return .playlist(playlist)
        case .album(let album): return .album(album)
        }
    }
}

/// Daten für „Entdecken“.
@MainActor
@Observable
final class BrowseModel {
    var hero: LoadState<[BrowseHeroItem]> = .idle
    var newSongs: LoadState<[Track]> = .idle
    var monthlyTop: LoadState<[Track]> = .idle
    var jamendoAlbums: LoadState<[Album]> = .idle

    private var catalog: MusicCatalog { .shared }

    func loadHero(force: Bool = false) async {
        if hero.value != nil && !force { return }
        if hero.value == nil { hero = .loading }
        let catalog = self.catalog
        let result = await LoadState.run { () async throws -> [BrowseHeroItem] in
            async let playlists = try? catalog.trendingPlaylists(limit: 20)
            async let albums = try? catalog.trendingAlbums(limit: 20)
            let lists = (await playlists ?? []).prefix(5).map(BrowseHeroItem.playlist)
            let records = (await albums ?? []).prefix(5).map(BrowseHeroItem.album)
            var items: [BrowseHeroItem] = []
            for index in 0..<max(lists.count, records.count) {
                if index < records.count { items.append(records[index]) }
                if index < lists.count { items.append(lists[index]) }
            }
            if items.isEmpty { throw KlangError.notFound }
            return items
        }
        apply(result, to: \.hero)
    }

    func loadNewSongs(force: Bool = false) async {
        if newSongs.value != nil && !force { return }
        if newSongs.value == nil { newSongs = .loading }
        let catalog = self.catalog
        apply(await LoadState.run { try await catalog.newMusic(limit: 40) }, to: \.newSongs)
    }

    func loadMonthlyTop(force: Bool = false) async {
        if monthlyTop.value != nil && !force { return }
        if monthlyTop.value == nil { monthlyTop = .loading }
        let catalog = self.catalog
        apply(await LoadState.run { try await catalog.trendingTracks(time: .month, limit: 40) }, to: \.monthlyTop)
    }

    func loadJamendoAlbums(force: Bool = false) async {
        if jamendoAlbums.value != nil && !force { return }
        if jamendoAlbums.value == nil { jamendoAlbums = .loading }
        let catalog = self.catalog
        apply(await LoadState.run { try await catalog.jamendoAlbums(limit: 20) }, to: \.jamendoAlbums)
    }

    func refresh(includeJamendo: Bool) async {
        await catalog.clearCaches()
        async let hero: Void = loadHero(force: true)
        async let songs: Void = loadNewSongs(force: true)
        async let top: Void = loadMonthlyTop(force: true)
        _ = await (hero, songs, top)
        if includeJamendo {
            await loadJamendoAlbums(force: true)
        }
    }

    private func apply<Value>(_ result: LoadState<Value>, to keyPath: ReferenceWritableKeyPath<BrowseModel, LoadState<Value>>) {
        switch result {
        case .idle:
            if self[keyPath: keyPath].value == nil { self[keyPath: keyPath] = .idle }
        case .failed:
            if self[keyPath: keyPath].value == nil { self[keyPath: keyPath] = result }
        default:
            self[keyPath: keyPath] = result
        }
    }
}

/// Tab „Entdecken“: Highlights, neue Songs, Charts, Stimmungen, Sender und Genres.
struct BrowseView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Environment(NetworkMonitor.self) private var network

    @State private var model = BrowseModel()

    private var audiusEnabled: Bool { settings.isEnabled(.audius) }
    private var showsJamendo: Bool { settings.isEnabled(.jamendo) && MusicCatalog.shared.isJamendoConfigured }

    private let genreColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
                if !network.isOnline {
                    OfflineBanner()
                }

                if audiusEnabled {
                    heroCarousel
                        .task { await model.loadHero() }

                    ShelfSection(title: "Neue Songs", subtitle: "Gerade erschienen und im Kommen", state: model.newSongs, isEmpty: { $0.isEmpty }, seeAll: { tracks in
                        router.open(.tracks(title: "Neue Songs", tracks: tracks))
                    }, placeholderHeight: 260) { tracks in
                        TrackGridShelf(tracks: tracks, title: "Neue Songs")
                    }
                    .task { await model.loadNewSongs() }

                    ShelfSection(title: "Top-Songs des Monats", state: model.monthlyTop, isEmpty: { $0.isEmpty }, seeAll: { _ in
                        router.open(.charts)
                    }) { tracks in
                        HorizontalShelf(items: tracks) { track in
                            TrackCard(track: track, queue: tracks, origin: .stationSeed(.trending))
                        }
                    }
                    .task { await model.loadMonthlyTop() }

                    chartsShortcut
                }

                categoryShelf(title: "Stimmungen", moods: Mood.moods)
                categoryShelf(title: "Aktivitäten", moods: Mood.activities)

                if audiusEnabled {
                    stationSeeds
                }

                if showsJamendo {
                    ShelfSection(title: "Jamendo-Alben", subtitle: "Unabhängige Musik unter Creative Commons", state: model.jamendoAlbums, isEmpty: { $0.isEmpty }, seeAll: { albums in
                        router.open(.albums(title: "Jamendo-Alben", albums: albums))
                    }) { albums in
                        HorizontalShelf(items: albums) { album in
                            AlbumCard(album: album)
                        }
                    }
                    .task { await model.loadJamendoAlbums() }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Genres")
                    LazyVGrid(columns: genreColumns, spacing: 12) {
                        ForEach(Genre.all) { genre in
                            GenreTile(genre: genre, height: 100)
                        }
                    }
                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .navigationTitle("Entdecken")
        .refreshable {
            await model.refresh(includeJamendo: showsJamendo)
        }
    }

    // MARK: - Karussell

    @ViewBuilder
    private var heroCarousel: some View {
        switch model.hero {
        case .loaded(let items):
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: KlangMetrics.shelfSpacing) {
                    ForEach(items) { item in
                        HeroCard(caption: item.caption, title: item.title, subtitle: item.subtitle, artworkURL: item.artworkURL) {
                            router.open(item.route)
                        }
                        .containerRelativeFrame(.horizontal) { length, _ in
                            length - KlangMetrics.horizontalPadding * 2
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        case .failed:
            EmptyView()
        case .idle, .loading:
            RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
                .aspectRatio(1.55, contentMode: .fit)
                .padding(.top, 52)
                .padding(.horizontal, KlangMetrics.horizontalPadding)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Charts

    private var chartsShortcut: some View {
        Button {
            router.open(.charts)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(KlangGradients.linear("#FF2E5B", "#8E5CF7"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Charts")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Top-Songs, -Alben und -Playlists nach Genre und Zeitraum")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, KlangMetrics.horizontalPadding)
    }

    // MARK: - Stimmungen & Aktivitäten

    private func categoryShelf(title: String, moods: [Mood]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            HorizontalShelf(items: moods, itemWidth: 170) { mood in
                MoodTile(mood: mood, height: 96)
            }
        }
    }

    // MARK: - Sender

    private var stationSeeds: some View {
        let seeds: [StationSeed] = [.trending] + Genre.all.prefix(9).map { StationSeed.genre($0) }
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Klang Sender", subtitle: "Endlose Musik nach Genre – tippen zum Starten")
            HorizontalShelf(items: seeds.map(IdentifiedSeed.init)) { item in
                StationSeedCard(seed: item.seed)
            }
        }
    }
}

/// Hilfstyp, damit Sender-Startpunkte in Regalen angezeigt werden können.
struct IdentifiedSeed: Identifiable {
    let seed: StationSeed
    var id: String { seed.title }
}
