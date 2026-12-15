import SwiftUI
import SwiftData
import KlangCore

/// Suchbereich: Katalog (alle Quellen) oder eigene Mediathek.
enum SearchScope: String, CaseIterable, Identifiable {
    case catalog, library
    var id: String { rawValue }
    var title: String { self == .catalog ? "Katalog" : "Mediathek" }
}

/// Zustand der Suche (Vorschläge, Ergebnisse, Filter).
@MainActor
@Observable
final class SearchModel {
    var query = ""
    var scope: SearchScope = .catalog
    var category: SearchCategory = .all
    var sort: SearchSortOrder = .relevance
    /// Vom Nutzer ausgeschlossene Quellen (zusätzlich zu den in den Einstellungen deaktivierten).
    var excludedSources: Set<MusicSource> = []

    var suggestions: [SearchSuggestion] = []
    var results: LoadState<SearchResults> = .idle
    var resultsQuery = ""

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    func options(enabled: Set<MusicSource>) -> SearchOptions {
        SearchOptions(sources: enabled.subtracting(excludedSources), category: category, sort: sort)
    }

    var filterSignature: String {
        "\(category.rawValue)|\(sort.rawValue)|\(excludedSources.map(\.rawValue).sorted().joined(separator: ","))"
    }

    func loadSuggestions(recent: [String], includeRemote: Bool) async {
        let text = trimmedQuery
        guard !text.isEmpty else {
            suggestions = []
            return
        }
        try? await Task.sleep(nanoseconds: 220_000_000)
        guard !Task.isCancelled else { return }
        let result = await MusicCatalog.shared.suggestions(for: text, recentQueries: recent, includeRemote: includeRemote)
        guard !Task.isCancelled, text == trimmedQuery else { return }
        suggestions = Array(result.prefix(8))
    }

    func search(enabled: Set<MusicSource>, debounce: Bool) async {
        let text = trimmedQuery
        guard !text.isEmpty, scope == .catalog else { return }
        if debounce {
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
        }
        if results.value == nil || resultsQuery != text {
            results = .loading
        }
        let options = self.options(enabled: enabled)
        let found = await MusicCatalog.shared.search(text, options: options)
        guard !Task.isCancelled, text == trimmedQuery else { return }
        resultsQuery = text
        results = .loaded(found)
    }
}

/// Tab „Suchen“.
struct SearchView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library

    @State private var model = SearchModel()

    var body: some View {
        @Bindable var model = model
        SearchContent(model: model)
            .navigationTitle("Suchen")
            .searchable(text: $model.query, prompt: model.scope == .catalog ? "Songs, Künstler:innen, Alben, Radio …" : "In deiner Mediathek")
            .searchScopes($model.scope) {
                ForEach(SearchScope.allCases) { scope in
                    Text(scope.title).tag(scope)
                }
            }
            .autocorrectionDisabled()
            .onSubmit(of: .search) {
                library.recordSearch(query: model.trimmedQuery)
                Task { await model.search(enabled: settings.enabledSources, debounce: false) }
            }
            .task(id: model.query) {
                await model.loadSuggestions(recent: library.recentSearchQueries(limit: 20), includeRemote: settings.isEnabled(.audius))
            }
            .task(id: "\(model.query)|\(model.scope.rawValue)|\(model.filterSignature)|\(settings.enabledSources.count)") {
                await model.search(enabled: settings.enabledSources, debounce: true)
            }
            .onAppear(perform: consumePendingQuery)
            .onChange(of: router.pendingSearchQuery) {
                consumePendingQuery()
            }
    }

    private func consumePendingQuery() {
        guard let pending = router.pendingSearchQuery else { return }
        router.pendingSearchQuery = nil
        model.scope = .catalog
        model.query = pending
        library.recordSearch(query: pending)
    }
}

/// Inhalt unterhalb des Suchfelds (liest den Suchstatus der Umgebung).
private struct SearchContent: View {
    @Bindable var model: SearchModel

    @Environment(\.isSearching) private var isSearching
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(PlaybackController.self) private var player
    @Environment(NetworkMonitor.self) private var network

    var body: some View {
        Group {
            if model.trimmedQuery.isEmpty {
                SearchHome()
            } else if model.scope == .library {
                LibrarySearchResults(query: model.trimmedQuery)
            } else {
                catalogResults
            }
        }
        .onChange(of: isSearching) { _, searching in
            if !searching && model.trimmedQuery.count >= 2 && model.results.value != nil {
                library.recordSearch(query: model.trimmedQuery)
            }
        }
    }

    // MARK: Katalog

    private var catalogResults: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if !network.isOnline {
                    OfflineBanner()
                }

                if isSearching && !model.suggestions.isEmpty && model.resultsQuery != model.trimmedQuery {
                    suggestionList
                }

                filterBar

                switch model.results {
                case .idle, .loading:
                    LoadingView(text: "Suche in allen Quellen …")
                case .failed(let message):
                    ErrorStateView(message: message) {
                        await model.search(enabled: settings.enabledSources, debounce: false)
                    }
                case .loaded(let results):
                    if results.isEmpty {
                        ContentUnavailableView.search(text: results.query)
                    } else {
                        SearchResultsSections(results: results, category: model.category) { item in
                            library.recordSearch(item: item)
                        }
                    }
                    if !results.failedSources.isEmpty {
                        Label("Keine Antwort von: \(results.failedSources.map(\.displayName).joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, KlangMetrics.horizontalPadding)
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.suggestions) { suggestion in
                Button {
                    select(suggestion)
                } label: {
                    HStack(spacing: 12) {
                        if let item = suggestion.item, suggestion.kind == .item {
                            ArtworkImage(
                                url: item.artwork?.url(forPointSize: 40),
                                pointSize: 40,
                                cornerRadius: KlangMetrics.smallCorner,
                                placeholderSymbol: symbol(for: item),
                                placeholderSeed: item.title,
                                isCircular: { if case .artist = item { return true } else { return false } }()
                            )
                            .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(item.subtitle)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        } else {
                            Image(systemName: suggestion.kind == .recent ? "clock.arrow.circlepath" : (suggestion.kind == .genre ? "guitars" : "magnifyingglass"))
                                .foregroundStyle(.secondary)
                                .frame(width: 40)
                            Text(suggestion.text)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if suggestion.kind != .item {
                            Image(systemName: "arrow.up.left")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
                    .padding(.leading, 52)
            }
        }
        .padding(.horizontal, KlangMetrics.horizontalPadding)
    }

    private func symbol(for item: MusicItem) -> String {
        switch item {
        case .track: return "music.note"
        case .album: return "square.stack"
        case .artist: return "music.mic"
        case .playlist: return "music.note.list"
        case .station: return "antenna.radiowaves.left.and.right"
        case .genre: return "guitars"
        }
    }

    private func select(_ suggestion: SearchSuggestion) {
        if suggestion.kind == .item, let item = suggestion.item {
            library.recordSearch(item: item)
            SearchItemOpener(player: player, router: router).open(item)
            return
        }
        if suggestion.kind == .genre, case .genre(let genre)? = suggestion.item {
            router.open(.genre(genre))
            return
        }
        model.query = suggestion.text
        library.recordSearch(query: suggestion.text)
    }

    private var filterBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(SearchCategory.allCases) { category in
                    if category != .stations || settings.isEnabled(.radioBrowser) {
                        ChipButton(title: category.displayName, isSelected: model.category == category) {
                            model.category = category
                        }
                    }
                }
                Menu {
                    Picker("Sortieren", selection: $model.sort) {
                        ForEach(SearchSortOrder.allCases) { order in
                            Label(order.displayName, systemImage: order.symbolName).tag(order)
                        }
                    }
                    Section("Quellen") {
                        ForEach(MusicSource.allCases.filter { $0 != .local && settings.isEnabled($0) }) { source in
                            Toggle(isOn: Binding(
                                get: { !model.excludedSources.contains(source) },
                                set: { included in
                                    if included {
                                        model.excludedSources.remove(source)
                                    } else {
                                        model.excludedSources.insert(source)
                                    }
                                }
                            )) {
                                Label(source.displayName, systemImage: source.symbolName)
                            }
                        }
                    }
                } label: {
                    let isFiltered = model.sort != .relevance || !model.excludedSources.isEmpty
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                        Text(isFiltered ? "Gefiltert" : "Filter")
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background {
                        if isFiltered {
                            Capsule().fill(.tint).opacity(0.22)
                        } else {
                            Capsule().fill(Color.secondary.opacity(0.15))
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityLabel("Sortierung und Quellen")
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)
    }
}

/// Öffnet oder spielt ein Element aus der Suche.
@MainActor
struct SearchItemOpener {
    let player: PlaybackController
    let router: AppRouter

    func open(_ item: MusicItem) {
        switch item {
        case .track(let track): player.play([track], origin: .item(item))
        case .album(let album): router.open(.album(album))
        case .artist(let artist): router.open(.artist(artist))
        case .playlist(let playlist): router.open(.playlist(playlist))
        case .station(let station): player.playRadio(station)
        case .genre(let genre): router.open(.genre(genre))
        }
    }
}

// MARK: - Ergebnisse

/// Ergebnisse nach Kategorien (Top-Treffer, Songs, Künstler:innen, Alben, Playlists, Radio, Genres).
private struct SearchResultsSections: View {
    let results: SearchResults
    let category: SearchCategory
    let didSelect: (MusicItem) -> Void

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        if category == .all {
            overview
        } else {
            fullList
        }
    }

    @ViewBuilder
    private var overview: some View {
        if let top = results.topResult {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Top-Treffer")
                TopResultCard(item: top) {
                    didSelect(top)
                }
                .padding(.horizontal, KlangMetrics.horizontalPadding)
            }
        }

        if !results.tracks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Songs") {
                    router.open(.tracks(title: "Songs: \(results.query)", tracks: results.tracks))
                }
                TrackListSection(tracks: Array(results.tracks.prefix(5))) { index in
                    player.play(results.tracks, startingAt: index, title: "Suche: \(results.query)")
                    didSelect(.track(results.tracks[index]))
                }
            }
        }

        if !results.artists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Künstler:innen") {
                    router.open(.artists(title: "Künstler:innen: \(results.query)", artists: results.artists))
                }
                HorizontalShelf(items: results.artists, itemWidth: 120) { artist in
                    ArtistCard(artist: artist)
                }
            }
        }

        if !results.albums.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Alben") {
                    router.open(.albums(title: "Alben: \(results.query)", albums: results.albums))
                }
                HorizontalShelf(items: results.albums) { album in
                    AlbumCard(album: album)
                }
            }
        }

        if !results.playlists.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Playlists") {
                    router.open(.playlists(title: "Playlists: \(results.query)", playlists: results.playlists))
                }
                HorizontalShelf(items: results.playlists) { playlist in
                    PlaylistCard(playlist: playlist)
                }
            }
        }

        if !results.stations.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "Radiosender") {
                    router.open(.stations(title: "Radio: \(results.query)", stations: results.stations))
                }
                StationListPreview(stations: results.stations, limit: 4)
            }
        }

        if !results.genres.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Genres")
                HorizontalShelf(items: results.genres, itemWidth: 170) { genre in
                    GenreTile(genre: genre, height: 96)
                }
            }
        }
    }

    @ViewBuilder
    private var fullList: some View {
        switch category {
        case .all:
            EmptyView()
        case .songs:
            if results.tracks.isEmpty {
                ContentUnavailableView.search(text: results.query)
            } else {
                PlayShuffleButtons {
                    player.play(results.tracks, shuffle: false, title: "Suche: \(results.query)")
                } shuffle: {
                    player.play(results.tracks, shuffle: true, title: "Suche: \(results.query)")
                }
                .padding(.horizontal, KlangMetrics.horizontalPadding)
                TrackListSection(tracks: results.tracks) { index in
                    player.play(results.tracks, startingAt: index, title: "Suche: \(results.query)")
                    didSelect(.track(results.tracks[index]))
                }
            }
        case .artists:
            if results.artists.isEmpty {
                ContentUnavailableView.search(text: results.query)
            } else {
                CardGrid(items: results.artists, minimumWidth: 105, spacing: 14) { artist in
                    ArtistCard(artist: artist)
                }
            }
        case .albums:
            if results.albums.isEmpty {
                ContentUnavailableView.search(text: results.query)
            } else {
                CardGrid(items: results.albums) { album in
                    AlbumCard(album: album)
                }
            }
        case .playlists:
            if results.playlists.isEmpty {
                ContentUnavailableView.search(text: results.query)
            } else {
                CardGrid(items: results.playlists) { playlist in
                    PlaylistCard(playlist: playlist)
                }
            }
        case .stations:
            if results.stations.isEmpty {
                ContentUnavailableView.search(text: results.query)
            } else {
                StationListPreview(stations: results.stations, limit: results.stations.count)
            }
        }
    }
}

/// Große Karte für den besten Treffer.
private struct TopResultCard: View {
    let item: MusicItem
    let didSelect: () -> Void

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(ToastCenter.self) private var toasts

    private var isCircular: Bool {
        if case .artist = item { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 14) {
            Button {
                didSelect()
                SearchItemOpener(player: player, router: router).open(item)
            } label: {
                HStack(spacing: 14) {
                    Group {
                        if case .station(let station) = item {
                            StationArtwork(station: station)
                        } else {
                            ArtworkImage(url: item.artwork?.url(forPointSize: 96), pointSize: 96, cornerRadius: KlangMetrics.cardCorner, placeholderSeed: item.title, isCircular: isCircular)
                        }
                    }
                    .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)

            Button {
                didSelect()
                Task {
                    await ItemActions(player: player, library: library, downloads: downloads, toasts: toasts).play(item)
                }
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.tint, in: Circle())
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Abspielen")
        }
        .padding(14)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
        .contextMenu {
            ItemMenuItems(item: item)
        }
    }
}

// MARK: - Startseite der Suche

/// Suchverlauf und Kategorien, solange kein Begriff eingegeben ist.
private struct SearchHome: View {
    @Query private var history: [SearchHistoryEntry]

    init() {
        var descriptor = FetchDescriptor<SearchHistoryEntry>(sortBy: [SortDescriptor(\SearchHistoryEntry.searchedAt, order: .reverse)])
        descriptor.fetchLimit = 12
        _history = Query(descriptor)
    }

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
                if !history.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Zuletzt gesucht")
                                .font(.title2.weight(.bold))
                            Spacer()
                            Button("Löschen") {
                                library.clearSearchHistory()
                            }
                            .font(.subheadline.weight(.semibold))
                        }
                        .padding(.horizontal, KlangMetrics.horizontalPadding)

                        VStack(spacing: 0) {
                            ForEach(history) { entry in
                                historyRow(entry)
                                Divider()
                                    .padding(.leading, KlangMetrics.horizontalPadding + 52)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Kategorien durchsuchen")
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Genre.all) { genre in
                            GenreTile(genre: genre, height: 108)
                        }
                    }
                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Stimmungen & Aktivitäten")
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Mood.all) { mood in
                            MoodTile(mood: mood, height: 108)
                        }
                    }
                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                }
            }
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private func historyRow(_ entry: SearchHistoryEntry) -> some View {
        HStack(spacing: 12) {
            Button {
                if let item = entry.item {
                    library.recordSearch(item: item)
                    SearchItemOpener(player: player, router: router).open(item)
                } else {
                    router.search(entry.text)
                }
            } label: {
                HStack(spacing: 12) {
                    if let item = entry.item {
                        Group {
                            if case .station(let station) = item {
                                StationArtwork(station: station, cornerRadius: KlangMetrics.smallCorner)
                            } else {
                                ArtworkImage(url: item.artwork?.url(forPointSize: 40), pointSize: 40, cornerRadius: KlangMetrics.smallCorner, placeholderSeed: item.title, isCircular: { if case .artist = item { return true } else { return false } }())
                            }
                        }
                        .frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(item.subtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .frame(width: 40, height: 40)
                        Text(entry.text)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                library.deleteSearchEntry(entry)
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Aus dem Verlauf entfernen")
        }
        .padding(.horizontal, KlangMetrics.horizontalPadding)
        .padding(.vertical, 6)
    }
}

// MARK: - Mediathek durchsuchen

/// Treffer in der eigenen Mediathek (Songs, Playlists, gespeicherte Alben und Künstler:innen).
private struct LibrarySearchResults: View {
    let query: String

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        let _ = library.revision
        let tokens = query.searchTokens
        let matches: (String) -> Bool = { text in
            let haystack = text.normalizedForSearch
            return tokens.allSatisfy { haystack.contains($0) }
        }
        let tracks = library.libraryRecords()
            .filter { matches("\($0.title) \($0.artistName) \($0.albumTitle)") }
            .prefix(100)
            .compactMap(\.track)
        let playlists = library.allPlaylists().filter { matches("\($0.name) \($0.details)") }
        let saved = ["album", "artist", "playlist"].flatMap { library.savedItems(kind: $0) }.filter { matches("\($0.title) \($0.subtitle)") }

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if tracks.isEmpty && playlists.isEmpty && saved.isEmpty {
                    ContentUnavailableView("Nichts in deiner Mediathek", systemImage: "square.stack", description: Text("Keine Treffer für „\(query)“. Wechsle zu „Katalog“, um in allen Quellen zu suchen."))
                        .padding(.top, 40)
                }
                if !playlists.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Meine Playlists")
                        HorizontalShelf(items: playlists) { playlist in
                            UserPlaylistCard(playlist: playlist)
                        }
                    }
                }
                if !saved.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Gespeichert")
                        HorizontalShelf(items: saved) { item in
                            switch item {
                            case .album(let album): AlbumCard(album: album)
                            case .artist(let artist): ArtistCard(artist: artist)
                            case .playlist(let playlist): PlaylistCard(playlist: playlist)
                            default: EmptyView()
                            }
                        }
                    }
                }
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "Songs")
                        TrackListSection(tracks: tracks) { index in
                            player.play(tracks, startingAt: index, title: "Mediathek: \(query)")
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}
