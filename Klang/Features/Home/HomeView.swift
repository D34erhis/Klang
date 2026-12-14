import SwiftUI
import KlangCore

/// Abschnitte von „Jetzt hören“, die aus dem Netz geladen werden.
enum HomeFeedSection: CaseIterable {
    case trending, newMusic, artistPick, genrePick, playlists, albums, creativeCommons, live, netlabels, nearbyStations
}

/// Eingaben, von denen der Feed abhängt.
struct HomeFeedContext {
    var countryCode: String
    var profile: ListeningProfile
}

/// Daten für „Jetzt hören“: jeder Abschnitt lädt erst, wenn er sichtbar wird.
@MainActor
@Observable
final class HomeModel {
    struct ArtistPick {
        var name: String
        var related: [Artist]
        var tracks: [Track]
    }

    struct GenrePick {
        var genre: Genre
        var tracks: [Track]
    }

    var trending: LoadState<[Track]> = .idle
    var newMusic: LoadState<[Track]> = .idle
    var playlists: LoadState<[Playlist]> = .idle
    var albums: LoadState<[Album]> = .idle
    var creativeCommons: LoadState<[Track]> = .idle
    var live: LoadState<[Album]> = .idle
    var netlabels: LoadState<[Album]> = .idle
    var nearbyStations: LoadState<[RadioStation]> = .idle
    var artistPick: LoadState<ArtistPick?> = .idle
    var genrePick: LoadState<GenrePick?> = .idle

    @ObservationIgnored private var stationCountry: String?
    @ObservationIgnored private var pickedArtistID: String?
    @ObservationIgnored private var pickedGenreID: String?

    private var catalog: MusicCatalog { .shared }

    func load(_ section: HomeFeedSection, context: HomeFeedContext, force: Bool = false) async {
        let catalog = self.catalog
        switch section {
        case .trending:
            await load(\.trending, force: force) { try await catalog.trendingTracks(limit: 40) }
        case .newMusic:
            await load(\.newMusic, force: force) { try await catalog.newMusic(limit: 30) }
        case .playlists:
            await load(\.playlists, force: force) { try await catalog.trendingPlaylists(limit: 20) }
        case .albums:
            await load(\.albums, force: force) { try await catalog.trendingAlbums(limit: 20) }
        case .creativeCommons:
            await load(\.creativeCommons, force: force) { try await catalog.creativeCommonsHighlights(limit: 20) }
        case .live:
            await load(\.live, force: force) { try await catalog.liveConcerts(limit: 16) }
        case .netlabels:
            await load(\.netlabels, force: force) { try await catalog.netlabelAlbums(limit: 16) }
        case .nearbyStations:
            let country = context.countryCode
            let changed = stationCountry != country
            await load(\.nearbyStations, force: force || changed) { try await catalog.topStations(countryCode: country, limit: 20) }
            if nearbyStations.value != nil { stationCountry = country }
        case .artistPick:
            let candidate = context.profile.topArtists.first { catalog.canOpen(id: $0.id) }
            let changed = pickedArtistID != candidate?.id
            await load(\.artistPick, force: force || changed) {
                guard let candidate, let id = candidate.id else { return nil }
                let detail = try await catalog.artistDetail(id: id, name: candidate.name)
                return ArtistPick(name: detail.artist.name, related: detail.related, tracks: detail.topTracks)
            }
            if artistPick.value != nil { pickedArtistID = candidate?.id }
        case .genrePick:
            let genre = context.profile.topGenres.compactMap { Genre.matching($0) }.first { $0.audiusGenre != nil }
            let changed = pickedGenreID != genre?.id
            await load(\.genrePick, force: force || changed) {
                guard let genre else { return nil }
                let tracks = try await catalog.trendingTracks(genre: genre.audiusGenre, time: .month, limit: 30)
                return GenrePick(genre: genre, tracks: tracks)
            }
            if genrePick.value != nil { pickedGenreID = genre?.id }
        }
    }

    /// Lädt alle bereits angezeigten Abschnitte neu (Ziehen zum Aktualisieren).
    func refresh(context: HomeFeedContext, sections: [HomeFeedSection]) async {
        await catalog.clearCaches()
        await withTaskGroup(of: Void.self) { group in
            for section in sections {
                group.addTask { @MainActor in
                    await self.load(section, context: context, force: true)
                }
            }
        }
    }

    private func load<Value>(
        _ keyPath: ReferenceWritableKeyPath<HomeModel, LoadState<Value>>,
        force: Bool,
        operation: () async throws -> Value
    ) async {
        if !force, self[keyPath: keyPath].value != nil { return }
        if self[keyPath: keyPath].value == nil {
            self[keyPath: keyPath] = .loading
        }
        let result = await LoadState.run(operation)
        if case .idle = result {
            // Abgebrochen: vorhandene Daten behalten, sonst später erneut laden.
            if self[keyPath: keyPath].value == nil { self[keyPath: keyPath] = .idle }
            return
        }
        if case .failed = result, self[keyPath: keyPath].value != nil {
            return
        }
        self[keyPath: keyPath] = result
    }
}

/// Tab „Jetzt hören“: persönliche Mixe, zuletzt Gespieltes und Empfehlungen.
struct HomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(NetworkMonitor.self) private var network
    @Environment(AppRouter.self) private var router
    @Environment(PlaybackController.self) private var player

    @State private var model = HomeModel()

    private var context: HomeFeedContext {
        HomeFeedContext(countryCode: settings.radioCountryCode, profile: library.listeningProfile())
    }

    private var catalogEnabled: Bool { settings.isEnabled(.audius) }

    var body: some View {
        let _ = library.revision
        ScrollView {
            LazyVStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
                if !network.isOnline {
                    OfflineBanner()
                }

                topPicks

                recentlyPlayed

                if catalogEnabled {
                    feedSection(.trending) {
                        ShelfSection(title: "Angesagte Songs", subtitle: "Die meistgehörten Titel der Woche", state: model.trending, isEmpty: { $0.isEmpty }, seeAll: { _ in router.open(.charts) }) { tracks in
                            TrackGridShelf(tracks: tracks, origin: .stationSeed(.trending), title: "Angesagte Songs")
                        }
                    }
                }

                if catalogEnabled {
                    feedSection(.artistPick) {
                        artistPickSection
                    }
                }

                if catalogEnabled {
                    feedSection(.newMusic) {
                        ShelfSection(title: "Neue Musik", subtitle: "Frisch entdeckt und aufstrebend", state: model.newMusic, isEmpty: { $0.isEmpty }, seeAll: { tracks in router.open(.tracks(title: "Neue Musik", tracks: tracks)) }) { tracks in
                            HorizontalShelf(items: tracks) { track in
                                TrackCard(track: track, queue: tracks)
                            }
                        }
                    }
                }

                if catalogEnabled {
                    feedSection(.genrePick) {
                        genrePickSection
                    }
                }

                if catalogEnabled {
                    feedSection(.playlists) {
                        ShelfSection(title: "Beliebte Playlists", state: model.playlists, isEmpty: { $0.isEmpty }, seeAll: { playlists in router.open(.playlists(title: "Beliebte Playlists", playlists: playlists)) }) { playlists in
                            HorizontalShelf(items: playlists) { playlist in
                                PlaylistCard(playlist: playlist)
                            }
                        }
                    }
                }

                if catalogEnabled {
                    feedSection(.albums) {
                        ShelfSection(title: "Angesagte Alben", state: model.albums, isEmpty: { $0.isEmpty }, seeAll: { albums in router.open(.albums(title: "Angesagte Alben", albums: albums)) }) { albums in
                            HorizontalShelf(items: albums) { album in
                                AlbumCard(album: album)
                            }
                        }
                    }
                }

                if settings.isEnabled(.jamendo) || settings.isEnabled(.openverse) {
                    feedSection(.creativeCommons) {
                        ShelfSection(title: "Creative-Commons-Highlights", subtitle: "Frei lizenzierte Musik", state: model.creativeCommons, isEmpty: { $0.isEmpty }, seeAll: { tracks in router.open(.tracks(title: "Creative Commons", tracks: tracks)) }) { tracks in
                            HorizontalShelf(items: tracks) { track in
                                TrackCard(track: track, queue: tracks)
                            }
                        }
                    }
                }

                if settings.isEnabled(.internetArchive) {
                    feedSection(.live) {
                        ShelfSection(title: "Live-Konzerte", subtitle: "Mitschnitte aus dem Live Music Archive", state: model.live, isEmpty: { $0.isEmpty }, seeAll: { albums in router.open(.albums(title: "Live-Konzerte", albums: albums)) }) { albums in
                            HorizontalShelf(items: albums) { album in
                                AlbumCard(album: album)
                            }
                        }
                    }
                    feedSection(.netlabels) {
                        ShelfSection(title: "Netlabel-Entdeckungen", subtitle: "Unabhängige Labels, frei hörbar", state: model.netlabels, isEmpty: { $0.isEmpty }, seeAll: { albums in router.open(.albums(title: "Netlabel-Alben", albums: albums)) }) { albums in
                            HorizontalShelf(items: albums) { album in
                                AlbumCard(album: album)
                            }
                        }
                    }
                }

                if settings.isEnabled(.radioBrowser) {
                    favoriteStationsSection
                    feedSection(.nearbyStations) {
                        ShelfSection(
                            title: "Radio in \(AppSettings.countryName(for: settings.radioCountryCode))",
                            state: model.nearbyStations,
                            isEmpty: { $0.isEmpty },
                            seeAll: { stations in router.open(.stations(title: "Beliebte Sender", stations: stations)) },
                            placeholderHeight: 190
                        ) { stations in
                            HorizontalShelf(items: stations, itemWidth: 140) { station in
                                StationCard(station: station, context: stations)
                            }
                        }
                    }
                }

                SourcesFooter()
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .navigationTitle("Jetzt hören")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.present(.settings)
                } label: {
                    Image(systemName: "person.crop.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Einstellungen")
            }
        }
        .refreshable {
            await model.refresh(context: context, sections: HomeFeedSection.allCases)
        }
        .onChange(of: settings.radioCountryCode) {
            Task { await model.load(.nearbyStations, context: context) }
        }
        .onChange(of: network.isOnline) { _, isOnline in
            guard isOnline else { return }
            Task {
                for section in HomeFeedSection.allCases {
                    await model.load(section, context: context)
                }
            }
        }
    }

    /// Lädt den Abschnitt, sobald er sichtbar wird.
    private func feedSection<Content: View>(_ section: HomeFeedSection, @ViewBuilder content: () -> Content) -> some View {
        content()
            .task {
                await model.load(section, context: context)
            }
    }

    // MARK: - Top-Tipps

    private struct TopPick: Identifiable {
        enum Kind {
            case mix(SmartMix)
            case station(StationSeed)
        }

        let id: String
        let kind: Kind
        let caption: String
    }

    private var topPickItems: [TopPick] {
        var items: [TopPick] = []
        let online = network.isOnline
        let profile = library.listeningProfile()
        for mix in SmartMix.allCases where library.canBuild(mix) && (online || !mix.needsNetwork) {
            if (mix == .discoveryMix || mix == .chillMix) && !catalogEnabled { continue }
            items.append(TopPick(id: "mix-\(mix.rawValue)", kind: .mix(mix), caption: mix.needsNetwork ? "Für dich gemischt" : "Aus deiner Mediathek"))
        }
        if online && catalogEnabled {
            if let genre = profile.topGenres.compactMap({ Genre.matching($0) }).first {
                items.insert(TopPick(id: "seed-genre", kind: .station(.genre(genre)), caption: "Dein Lieblingsgenre"), at: min(1, items.count))
            }
            items.append(TopPick(id: "seed-trending", kind: .station(.trending), caption: "Endlos-Sender"))
        }
        return items
    }

    @ViewBuilder
    private var topPicks: some View {
        let items = topPickItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Top-Tipps für dich")
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: KlangMetrics.shelfSpacing) {
                        ForEach(items) { item in
                            topPickCard(item)
                                .frame(width: 250)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    @ViewBuilder
    private func topPickCard(_ item: TopPick) -> some View {
        switch item.kind {
        case .mix(let mix):
            LargeFeatureCard(caption: item.caption, title: mix.title, subtitle: mix.subtitle) {
                router.open(.smartMix(mix))
            } artwork: {
                MixArtwork(title: mix.title, gradient: KlangGradients.mix(mix), symbol: mix.symbolName, cornerRadius: KlangMetrics.largeCorner)
            }
        case .station(let seed):
            LargeFeatureCard(caption: item.caption, title: seed.title, subtitle: seed.subtitle) {
                Task { await player.playStation(seed) }
            } artwork: {
                MixArtwork(title: seed.title, subtitle: "Klang Sender", gradient: seedGradient(seed), symbol: "dot.radiowaves.left.and.right", cornerRadius: KlangMetrics.largeCorner)
            }
        }
    }

    private func seedGradient(_ seed: StationSeed) -> LinearGradient {
        switch seed {
        case .genre(let genre): return KlangGradients.genre(genre)
        case .mood(let mood): return KlangGradients.mood(mood)
        case .trending: return KlangGradients.linear("#FF2E5B", "#FF9F0A")
        case .artist(let artist): return KlangGradients.seeded(artist.name)
        case .track(let track): return KlangGradients.seeded(track.title)
        }
    }

    // MARK: - Zuletzt gespielt

    @ViewBuilder
    private var recentlyPlayed: some View {
        let origins = library.recentOrigins(limit: 15)
        if !origins.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Zuletzt gespielt") {
                    router.selectedTab = .library
                    router.paths[.library] = [.librarySection(.history)]
                }
                HorizontalShelf(items: origins) { origin in
                    OriginCard(origin: origin)
                }
            }
        }
    }

    // MARK: - Persönliche Empfehlungen

    @ViewBuilder
    private var artistPickSection: some View {
        switch model.artistPick {
        case .loaded(let pick?):
            if !pick.related.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Weil du \(pick.name) gehört hast", subtitle: "Ähnliche Künstler:innen") {
                        router.open(.artists(title: "Ähnlich wie \(pick.name)", artists: pick.related))
                    }
                    HorizontalShelf(items: pick.related, itemWidth: 130) { artist in
                        ArtistCard(artist: artist)
                    }
                }
            } else if !pick.tracks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Mehr von \(pick.name)") {
                        router.open(.tracks(title: pick.name, tracks: pick.tracks))
                    }
                    HorizontalShelf(items: pick.tracks) { track in
                        TrackCard(track: track, queue: pick.tracks)
                    }
                }
            }
        default:
            // Ohne Hörverlauf gibt es keine Empfehlung; kein Platzhalter, damit nichts springt.
            Color.clear.frame(height: 0)
        }
    }

    @ViewBuilder
    private var genrePickSection: some View {
        switch model.genrePick {
        case .loaded(let pick?):
            if !pick.tracks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Mehr \(pick.genre.name)", subtitle: "Passend zu deinem Geschmack") {
                        router.open(.genre(pick.genre))
                    }
                    HorizontalShelf(items: pick.tracks) { track in
                        TrackCard(track: track, queue: pick.tracks, origin: .item(.genre(pick.genre)))
                    }
                }
            }
        default:
            Color.clear.frame(height: 0)
        }
    }

    // MARK: - Lieblingssender

    @ViewBuilder
    private var favoriteStationsSection: some View {
        let stations = library.favoriteStations()
        if !stations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Deine Lieblingssender") {
                    router.open(.stations(title: "Lieblingssender", stations: stations))
                }
                HorizontalShelf(items: stations, itemWidth: 140) { station in
                    StationCard(station: station, context: stations)
                }
            }
        }
    }
}

/// Hinweis auf die Herkunft der Inhalte.
struct SourcesFooter: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Klang spielt ausschließlich frei und legal verfügbare Musik: Audius, Jamendo, Internet Archive und Openverse sowie Internetradio über radio-browser.info.")
            Text("Lizenzen und Quellen findest du bei jedem Titel unter „Titelinfos“.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, KlangMetrics.horizontalPadding)
        .padding(.top, 8)
    }
}
