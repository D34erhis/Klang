import SwiftUI
import KlangCore

/// Farbiger Kopfbereich für Genre- und Stimmungsseiten.
struct CategoryBanner: View {
    let title: String
    let subtitle: String
    let symbol: String
    let gradient: LinearGradient
    let stationTitle: String
    let startStation: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottomLeading) {
                gradient
                Image(systemName: symbol)
                    .font(.system(size: 150, weight: .bold))
                    .foregroundStyle(.white.opacity(0.18))
                    .rotationEffect(.degrees(14))
                    .offset(x: 40, y: 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.largeTitle.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(subtitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(20)
            }
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner + 4, style: .continuous))
            .accessibilityElement(children: .combine)

            Button(action: startStation) {
                Label(stationTitle, systemImage: "dot.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FilledPillButtonStyle())
        }
        .padding(.horizontal, KlangMetrics.horizontalPadding)
        .padding(.top, 8)
    }
}

// MARK: - Genre

/// Genre-Seite: angesagte und neue Titel, Playlists, Künstler:innen und passende Radiosender.
struct GenreDetailView: View {
    let genre: Genre

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @State private var state: LoadState<GenreContent> = .idle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
                CategoryBanner(
                    title: genre.name,
                    subtitle: "Angesagt, neu und live im Radio",
                    symbol: genre.symbolName,
                    gradient: KlangGradients.genre(genre),
                    stationTitle: "\(genre.name) Station starten"
                ) {
                    Task { await player.playStation(.genre(genre)) }
                }

                switch state {
                case .loaded(let content):
                    sections(content)
                case .failed(let message):
                    ErrorStateView(message: message) {
                        await load(force: true)
                    }
                case .idle, .loading:
                    LoadingView()
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(genre.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ItemMenuItems(item: .genre(genre))
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Weitere Optionen")
            }
        }
        .task {
            await load()
        }
        .refreshable {
            await load(force: true)
        }
    }

    @ViewBuilder
    private func sections(_ content: GenreContent) -> some View {
        let origin = PlaybackOrigin.item(.genre(genre))
        if !content.hotTracks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Angesagt in \(genre.name)") {
                    router.open(.tracks(title: "Angesagt: \(genre.name)", tracks: content.hotTracks))
                }
                TrackGridShelf(tracks: content.hotTracks, origin: origin, title: genre.name)
            }
        }
        if !content.newTracks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Neu erschienen") {
                    router.open(.tracks(title: "Neu: \(genre.name)", tracks: content.newTracks))
                }
                HorizontalShelf(items: content.newTracks) { track in
                    TrackCard(track: track, queue: content.newTracks, origin: origin)
                }
            }
        }
        if !content.playlists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Playlists") {
                    router.open(.playlists(title: "Playlists: \(genre.name)", playlists: content.playlists))
                }
                HorizontalShelf(items: content.playlists) { playlist in
                    PlaylistCard(playlist: playlist)
                }
            }
        }
        if !content.artists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Künstler:innen") {
                    router.open(.artists(title: "Künstler:innen: \(genre.name)", artists: content.artists))
                }
                HorizontalShelf(items: content.artists, itemWidth: 130) { artist in
                    ArtistCard(artist: artist)
                }
            }
        }
        if !content.stations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Radiosender") {
                    if let tag = genre.radioTag {
                        router.open(.radioTag(tag: tag, title: "\(genre.name) Radio"))
                    } else {
                        router.open(.stations(title: "\(genre.name) Radio", stations: content.stations))
                    }
                }
                HorizontalShelf(items: content.stations, itemWidth: 140) { station in
                    StationCard(station: station, context: content.stations)
                }
            }
        }
        if content.hotTracks.isEmpty && content.newTracks.isEmpty && content.playlists.isEmpty && content.stations.isEmpty {
            ContentUnavailableView("Gerade keine Inhalte", systemImage: genre.symbolName, description: Text("Für dieses Genre wurden keine frei verfügbaren Inhalte gefunden."))
        }
    }

    private func load(force: Bool = false) async {
        if state.value != nil && !force { return }
        if state.value == nil { state = .loading }
        let genre = self.genre
        let catalog = MusicCatalog.shared
        state = await LoadState.run { try await catalog.genreContent(for: genre) }
    }
}

// MARK: - Stimmung & Aktivität

/// Titel passend zu einer Stimmung oder Aktivität.
struct MoodDetailView: View {
    let mood: Mood

    @Environment(PlaybackController.self) private var player
    @State private var state: LoadState<[Track]> = .idle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CategoryBanner(
                    title: mood.name,
                    subtitle: mood.category == .mood ? "Musik für deine Stimmung" : "Der passende Soundtrack",
                    symbol: mood.symbolName,
                    gradient: KlangGradients.mood(mood),
                    stationTitle: "Endlos-Sender starten"
                ) {
                    Task { await player.playStation(.mood(mood)) }
                }

                switch state {
                case .loaded(let tracks):
                    if tracks.isEmpty {
                        ContentUnavailableView("Keine Titel gefunden", systemImage: mood.symbolName)
                    } else {
                        let origin = PlaybackOrigin.stationSeed(.mood(mood))
                        VStack(spacing: 0) {
                            PlayShuffleButtons {
                                player.play(tracks, shuffle: false, origin: origin, title: mood.name)
                            } shuffle: {
                                player.play(tracks, shuffle: true, origin: origin, title: mood.name)
                            }
                            .padding(.horizontal, KlangMetrics.horizontalPadding)
                            .padding(.bottom, 12)
                            TrackListSection(tracks: tracks) { index in
                                player.play(tracks, startingAt: index, origin: origin, title: mood.name)
                            }
                        }
                    }
                case .failed(let message):
                    ErrorStateView(message: message) {
                        await load(force: true)
                    }
                case .idle, .loading:
                    LoadingView()
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(mood.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
        }
        .refreshable {
            await load(force: true)
        }
    }

    private func load(force: Bool = false) async {
        if state.value != nil && !force { return }
        if state.value == nil { state = .loading }
        let mood = self.mood
        let catalog = MusicCatalog.shared
        state = await LoadState.run { try await catalog.moodTracks(mood, limit: 60) }
    }
}

// MARK: - Charts

/// Charts: meistgespielte Titel, Alben und Playlists, filterbar nach Zeitraum und Genre.
struct ChartsView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case songs, albums, playlists
        var id: String { rawValue }
        var title: String {
            switch self {
            case .songs: return "Songs"
            case .albums: return "Alben"
            case .playlists: return "Playlists"
            }
        }
    }

    private struct SongQuery: Equatable {
        var time: AudiusClient.TimeRange
        var genreID: String?
    }

    @Environment(PlaybackController.self) private var player
    @State private var kind: Kind = .songs
    @State private var time: AudiusClient.TimeRange = .week
    @State private var genreID: String?
    @State private var songs: LoadState<[Track]> = .idle
    @State private var loadedQuery: SongQuery?
    @State private var albums: LoadState<[Album]> = .idle
    @State private var playlists: LoadState<[Playlist]> = .idle

    private var selectedGenre: Genre? { genreID.flatMap(Genre.with(id:)) }

    private var chartGenres: [Genre] { Genre.all.filter { $0.audiusGenre != nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Kategorie", selection: $kind) {
                    ForEach(Kind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, KlangMetrics.horizontalPadding)

                switch kind {
                case .songs: songsSection
                case .albums: albumsSection
                case .playlists: playlistsSection
                }
            }
            .padding(.vertical, 8)
            .padding(.bottom, 24)
        }
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.large)
        .task(id: SongQuery(time: time, genreID: genreID)) {
            await loadSongs()
        }
        .task(id: kind) {
            switch kind {
            case .songs: break
            case .albums: await loadAlbums()
            case .playlists: await loadPlaylists()
            }
        }
        .refreshable {
            switch kind {
            case .songs: await loadSongs(force: true)
            case .albums: await loadAlbums(force: true)
            case .playlists: await loadPlaylists(force: true)
            }
        }
    }

    private var songsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Zeitraum", selection: $time) {
                            ForEach(AudiusClient.TimeRange.allCases, id: \.self) { range in
                                Text(range.displayName).tag(range)
                            }
                        }
                    } label: {
                        filterLabel(time.displayName, symbol: "calendar")
                    }
                    Menu {
                        Picker("Genre", selection: $genreID) {
                            Text("Alle Genres").tag(String?.none)
                            ForEach(chartGenres) { genre in
                                Text(genre.name).tag(Optional(genre.id))
                            }
                        }
                    } label: {
                        filterLabel(selectedGenre?.name ?? "Alle Genres", symbol: "guitars")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)

            switch songs {
            case .loaded(let tracks):
                if tracks.isEmpty {
                    ContentUnavailableView("Keine Charts verfügbar", systemImage: "chart.line.uptrend.xyaxis")
                } else {
                    let title = "Charts · \(selectedGenre?.name ?? "Alle Genres")"
                    VStack(spacing: 0) {
                        PlayShuffleButtons {
                            player.play(tracks, shuffle: false, origin: .stationSeed(.trending), title: title)
                        } shuffle: {
                            player.play(tracks, shuffle: true, origin: .stationSeed(.trending), title: title)
                        }
                        .padding(.horizontal, KlangMetrics.horizontalPadding)
                        .padding(.bottom, 10)
                        LazyVStack(spacing: 0) {
                            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                                VStack(spacing: 0) {
                                    HStack(spacing: 10) {
                                        Text("\(index + 1)")
                                            .font(.headline.monospacedDigit())
                                            .foregroundStyle(index < 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                            .frame(width: 28)
                                        TrackRow(track: track) {
                                            player.play(tracks, startingAt: index, origin: .stationSeed(.trending), title: title)
                                        }
                                    }
                                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                                    .padding(.vertical, 3)
                                    Divider()
                                        .padding(.leading, KlangMetrics.horizontalPadding + 98)
                                }
                            }
                        }
                    }
                }
            case .failed(let message):
                ErrorStateView(message: message) {
                    await loadSongs(force: true)
                }
            case .idle, .loading:
                LoadingView()
            }
        }
    }

    private var albumsSection: some View {
        LoadStateView(state: albums, retry: { await loadAlbums(force: true) }) { albums in
            if albums.isEmpty {
                ContentUnavailableView("Keine Alben", systemImage: "square.stack")
            } else {
                CardGrid(items: albums) { album in
                    AlbumCard(album: album)
                }
            }
        }
    }

    private var playlistsSection: some View {
        LoadStateView(state: playlists, retry: { await loadPlaylists(force: true) }) { playlists in
            if playlists.isEmpty {
                ContentUnavailableView("Keine Playlists", systemImage: "music.note.list")
            } else {
                CardGrid(items: playlists) { playlist in
                    PlaylistCard(playlist: playlist)
                }
            }
        }
    }

    private func filterLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .imageScale(.small)
            Text(title)
            Image(systemName: "chevron.down")
                .imageScale(.small)
                .font(.caption.weight(.bold))
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.secondary.opacity(0.15)))
        .foregroundStyle(.primary)
    }

    private func loadSongs(force: Bool = false) async {
        let query = SongQuery(time: time, genreID: genreID)
        if !force, loadedQuery == query, songs.value != nil { return }
        if songs.value == nil || loadedQuery != query { songs = .loading }
        let genre = selectedGenre?.audiusGenre
        let range = query.time
        let catalog = MusicCatalog.shared
        let result = await LoadState.run { try await catalog.trendingTracks(genre: genre, time: range, limit: 100) }
        guard !Task.isCancelled else { return }
        songs = result
        if result.value != nil { loadedQuery = query }
    }

    private func loadAlbums(force: Bool = false) async {
        if albums.value != nil && !force { return }
        if albums.value == nil { albums = .loading }
        let catalog = MusicCatalog.shared
        albums = await LoadState.run { try await catalog.trendingAlbums(limit: 60) }
    }

    private func loadPlaylists(force: Bool = false) async {
        if playlists.value != nil && !force { return }
        if playlists.value == nil { playlists = .loading }
        let catalog = MusicCatalog.shared
        playlists = await LoadState.run { try await catalog.trendingPlaylists(limit: 60) }
    }
}
