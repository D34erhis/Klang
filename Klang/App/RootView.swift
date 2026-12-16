import SwiftUI
import KlangCore

/// Hauptansicht: Tab-Leiste mit fünf Bereichen, Mini-Player, Vollbild-Player und Sheets.
struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(PlaybackController.self) private var player
    @Environment(LocalMusicImporter.self) private var importer
    @Environment(LibraryStore.self) private var library
    @Environment(NetworkMonitor.self) private var network
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.scenePhase) private var scenePhase
    @Namespace private var playerNamespace

    var body: some View {
        @Bindable var router = router
        tabs
            .fullScreenCover(isPresented: $router.isPlayerPresented) {
                NowPlayingView()
                    .navigationTransition(.zoom(sourceID: "miniPlayer", in: playerNamespace))
                    .tint(settings.accent.color)
            }
            .sheet(item: $router.sheet) { sheet in
                SheetContent(sheet: sheet)
            }
            .overlay {
                ToastOverlay()
            }
            .tint(settings.accent.color)
            .preferredColorScheme(settings.appearance.colorScheme)
            .onOpenURL { url in
                Task { await importer.handleOpenURL(url) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    player.saveNow()
                } else {
                    Task { await seedLibrary() }
                }
            }
            .onChange(of: network.isOnline) { _, online in
                if online {
                    Task { await seedLibrary() }
                }
            }
            .task {
                if !settings.didShowWelcome {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    router.present(.welcome)
                }
                #if DEBUG
                await runScreenshotDemoIfRequested()
                #endif
            }
            .task {
                // Etwas Abstand zum Start, damit die erste Seite zuerst lädt.
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await seedLibrary()
            }
    }

    /// Einmalig: Alben von Kanye West aus Apple Music in die Mediathek.
    private func seedLibrary() async {
        await AppleMusicLibrarySeeder.runIfNeeded(library: library, settings: settings, network: network, toasts: toasts)
    }

    #if DEBUG
    /// Nur für die automatischen Simulator-Screenshots (`-klang.demoPlayer YES`):
    /// spielt angesagte Songs und öffnet den Vollbild-Player.
    private func runScreenshotDemoIfRequested() async {
        guard UserDefaults.standard.bool(forKey: "klang.demoPlayer") else { return }
        guard let tracks = try? await MusicCatalog.shared.trendingTracks(limit: 40), !tracks.isEmpty else { return }
        player.play(tracks, startingAt: 0, origin: .stationSeed(.trending), title: "Angesagte Songs")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        router.isPlayerPresented = true
    }
    #endif

    @ViewBuilder
    private var tabs: some View {
        let tabView = TabView(selection: router.tabSelection) {
            Tab("Jetzt hören", systemImage: "play.circle.fill", value: AppTab.home) {
                TabNavigation(tab: .home) { HomeView() }
            }
            Tab("Entdecken", systemImage: "square.grid.2x2.fill", value: AppTab.browse) {
                TabNavigation(tab: .browse) { BrowseView() }
            }
            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: AppTab.radio) {
                TabNavigation(tab: .radio) { RadioView() }
            }
            Tab("Mediathek", systemImage: "square.stack.fill", value: AppTab.library) {
                TabNavigation(tab: .library) { LibraryView() }
            }
            Tab("Suchen", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                TabNavigation(tab: .search) { SearchView() }
            }
        }

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            tabView
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory {
                    MiniPlayerAccessory(namespace: playerNamespace)
                }
        } else {
            legacyTabs(tabView)
        }
        #else
        legacyTabs(tabView)
        #endif
    }

    /// iOS 18: Mini-Player schwebt über der Tab-Leiste.
    private func legacyTabs<Content: View>(_ content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                FloatingMiniPlayer(namespace: playerNamespace)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 49 + 6)
                    .ignoresSafeArea(.keyboard)
            }
    }

}

/// Inhalt der modalen Ansichten (aus der Hauptansicht und aus dem Player).
struct SheetContent: View {
    let sheet: AppSheet
    @Environment(AppSettings.self) private var settings

    var body: some View {
        content
            .tint(settings.accent.color)
            .overlay { ToastOverlay() }
    }

    @ViewBuilder
    private var content: some View {
        switch sheet {
        case .addToPlaylist(let tracks):
            AddToPlaylistSheet(tracks: tracks)
        case .newPlaylist(let tracks):
            PlaylistEditorView(mode: .create(tracks))
        case .editPlaylist(let id):
            PlaylistEditorView(mode: .edit(id))
        case .trackInfo(let track):
            TrackInfoSheet(track: track)
        case .settings:
            SettingsView()
        case .welcome:
            WelcomeView()
                .interactiveDismissDisabled()
        case .libraryTransfer:
            LibraryTransferView()
        }
    }
}

/// Navigationsstapel eines Tabs mit allen Zielen.
struct TabNavigation<Root: View>: View {
    let tab: AppTab
    @ViewBuilder let root: () -> Root
    @Environment(AppRouter.self) private var router

    var body: some View {
        NavigationStack(path: router.binding(for: tab)) {
            root()
                .navigationDestination(for: Route.self) { route in
                    RouteDestination(route: route)
                }
        }
        .modifier(LegacyMiniPlayerInset())
    }
}

/// Unter iOS 18 Platz für den schwebenden Mini-Player lassen.
struct LegacyMiniPlayerInset: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.safeAreaPadding(.bottom, KlangMetrics.miniPlayerHeight + 8)
        }
        #else
        content.safeAreaPadding(.bottom, KlangMetrics.miniPlayerHeight + 8)
        #endif
    }
}

/// Ordnet jedem Navigationsziel die passende Ansicht zu.
struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .album(let album):
            AlbumDetailView(album: album)
        case .albumID(let id, let title):
            AlbumDetailView(albumID: id, title: title)
        case .playlist(let playlist):
            PlaylistDetailView(playlist: playlist)
        case .artist(let artist):
            ArtistDetailView(artist: artist)
        case .artistID(let id, let name):
            ArtistDetailView(artistID: id, name: name)
        case .genre(let genre):
            GenreDetailView(genre: genre)
        case .mood(let mood):
            MoodDetailView(mood: mood)
        case .charts:
            ChartsView()
        case .tracks(let title, let tracks):
            TrackListView(title: title, tracks: tracks)
        case .albums(let title, let albums):
            AlbumGridView(title: title, albums: albums)
        case .playlists(let title, let playlists):
            PlaylistGridView(title: title, playlists: playlists)
        case .artists(let title, let artists):
            ArtistGridView(title: title, artists: artists)
        case .stations(let title, let stations):
            StationListView(title: title, stations: stations)
        case .radioTag(let tag, let title):
            StationListView(title: title, tag: tag)
        case .userPlaylist(let id):
            UserPlaylistView(playlistID: id)
        case .smartMix(let mix):
            SmartMixView(mix: mix)
        case .librarySection(let section):
            LibrarySectionView(section: section)
        case .localAlbum(let title, let artist):
            LocalAlbumView(title: title, artist: artist)
        case .localArtist(let name):
            LocalArtistView(name: name)
        }
    }
}
