import SwiftUI
import KlangCore

// MARK: - Titel

/// Sortierung für Titellisten.
enum TrackSortOrder: String, CaseIterable, Identifiable {
    case standard, title, artist, duration, popularity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .title: return "Titel"
        case .artist: return "Künstler:in"
        case .duration: return "Dauer"
        case .popularity: return "Beliebtheit"
        }
    }

    func apply(to tracks: [Track]) -> [Track] {
        switch self {
        case .standard:
            return tracks
        case .title:
            return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return tracks.sorted {
                let order = $0.artistName.localizedStandardCompare($1.artistName)
                return order == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : order == .orderedAscending
            }
        case .duration:
            return tracks.sorted { ($0.duration ?? 0) > ($1.duration ?? 0) }
        case .popularity:
            return tracks.sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }
        }
    }
}

/// Vollständige Titelliste („Alle anzeigen“) mit Sortierung und Filter.
struct TrackListView: View {
    let title: String
    let tracks: [Track]

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts

    @State private var sortOrder: TrackSortOrder = .standard
    @State private var filterText = ""

    private var visibleTracks: [Track] {
        let sorted = sortOrder.apply(to: tracks)
        let tokens = filterText.searchTokens
        guard !tokens.isEmpty else { return sorted }
        return sorted.filter { track in
            let haystack = "\(track.title) \(track.artistName) \(track.albumTitle ?? "")".normalizedForSearch
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        let visible = visibleTracks
        ScrollView {
            VStack(spacing: 0) {
                PlayShuffleButtons(isDisabled: visible.isEmpty) {
                    player.play(visible, shuffle: false, title: title)
                } shuffle: {
                    player.play(visible, shuffle: true, title: title)
                }
                .padding(.horizontal, KlangMetrics.horizontalPadding)
                .padding(.vertical, 12)

                if visible.isEmpty {
                    ContentUnavailableView.search(text: filterText)
                } else {
                    TrackListSection(tracks: visible) { index in
                        player.play(visible, startingAt: index, title: title)
                    }
                    Text(KlangFormat.trackCount(visible.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, KlangMetrics.horizontalPadding)
                        .padding(.vertical, 14)
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "In Liste suchen")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortieren nach", selection: $sortOrder) {
                        ForEach(TrackSortOrder.allCases) { order in
                            Text(order.displayName).tag(order)
                        }
                    }
                    Divider()
                    Button {
                        player.playLater(visible)
                        toasts.show("Wird später gespielt", symbol: "text.line.last.and.arrowtriangle.forward")
                    } label: {
                        Label("Später spielen", systemImage: "text.line.last.and.arrowtriangle.forward")
                    }
                    Button {
                        library.addToLibrary(visible)
                        toasts.show("\(KlangFormat.trackCount(visible.count)) hinzugefügt", symbol: "plus")
                    } label: {
                        Label("Alle zur Mediathek hinzufügen", systemImage: "plus")
                    }
                    Button {
                        router.present(.addToPlaylist(visible))
                    } label: {
                        Label("Alle zu einer Playlist hinzufügen …", systemImage: "text.badge.plus")
                    }
                    let downloadable = visible.filter(downloads.canDownload)
                    if !downloadable.isEmpty {
                        Button {
                            library.addToLibrary(downloadable)
                            downloads.download(downloadable)
                        } label: {
                            Label("Alle laden", systemImage: "arrow.down.circle")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .disabled(tracks.isEmpty)
                .accessibilityLabel("Optionen")
            }
        }
    }
}

// MARK: - Alben

enum AlbumSortOrder: String, CaseIterable, Identifiable {
    case standard, title, artist, newest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .title: return "Titel"
        case .artist: return "Künstler:in"
        case .newest: return "Neueste zuerst"
        }
    }

    func apply(to albums: [Album]) -> [Album] {
        switch self {
        case .standard:
            return albums
        case .title:
            return albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return albums.sorted { $0.artistName.localizedStandardCompare($1.artistName) == .orderedAscending }
        case .newest:
            return albums.sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
        }
    }
}

/// Raster aller Alben.
struct AlbumGridView: View {
    let title: String
    let albums: [Album]

    @State private var sortOrder: AlbumSortOrder = .standard

    var body: some View {
        let sorted = sortOrder.apply(to: albums)
        ScrollView {
            if albums.isEmpty {
                ContentUnavailableView("Keine Alben", systemImage: "square.stack")
            } else {
                CardGrid(items: sorted) { album in
                    AlbumCard(album: album, showsArtist: Set(albums.map(\.artistName)).count > 1)
                }
                .padding(.vertical, 12)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortieren nach", selection: $sortOrder) {
                        ForEach(AlbumSortOrder.allCases) { order in
                            Text(order.displayName).tag(order)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sortieren")
            }
        }
    }
}

// MARK: - Playlists

struct PlaylistGridView: View {
    let title: String
    let playlists: [Playlist]

    var body: some View {
        ScrollView {
            if playlists.isEmpty {
                ContentUnavailableView("Keine Playlists", systemImage: "music.note.list")
            } else {
                CardGrid(items: playlists) { playlist in
                    PlaylistCard(playlist: playlist)
                }
                .padding(.vertical, 12)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Künstler:innen

struct ArtistGridView: View {
    let title: String
    let artists: [Artist]

    var body: some View {
        ScrollView {
            if artists.isEmpty {
                ContentUnavailableView("Keine Künstler:innen", systemImage: "music.mic")
            } else {
                CardGrid(items: artists, minimumWidth: 105, spacing: 14) { artist in
                    ArtistCard(artist: artist)
                }
                .padding(.vertical, 12)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Radiosender

/// Liste von Radiosendern – entweder vorgegeben oder nach Stichwort geladen.
struct StationListView: View {
    let title: String
    private let fixedStations: [RadioStation]?
    private let tag: String?

    init(title: String, stations: [RadioStation]) {
        self.title = title
        fixedStations = stations
        tag = nil
    }

    init(title: String, tag: String) {
        self.title = title
        fixedStations = nil
        self.tag = tag
    }

    @Environment(AppSettings.self) private var settings
    @State private var state: LoadState<[RadioStation]> = .idle
    @State private var onlyMyCountry = false
    @State private var loadedRegion: Bool?
    @State private var filterText = ""

    var body: some View {
        Group {
            if let fixedStations {
                stationList(fixedStations)
            } else {
                switch state {
                case .loaded(let stations):
                    stationList(stations)
                case .failed(let message):
                    ScrollView {
                        ErrorStateView(message: message) {
                            await load(force: true)
                        }
                    }
                case .idle, .loading:
                    LoadingView(text: "Sender werden gesucht …")
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Sender filtern")
        .toolbar {
            if tag != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Region", selection: $onlyMyCountry) {
                            Text("Weltweit").tag(false)
                            Text(AppSettings.countryName(for: settings.radioCountryCode)).tag(true)
                        }
                    } label: {
                        Image(systemName: onlyMyCountry ? "mappin.circle.fill" : "globe")
                    }
                    .accessibilityLabel("Region")
                }
            }
        }
        .task(id: onlyMyCountry) {
            await load()
        }
    }

    private func filtered(_ stations: [RadioStation]) -> [RadioStation] {
        let tokens = filterText.searchTokens
        guard !tokens.isEmpty else { return stations }
        return stations.filter { station in
            let haystack = "\(station.name) \(station.displayTags) \(station.country ?? "")".normalizedForSearch
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    @ViewBuilder
    private func stationList(_ stations: [RadioStation]) -> some View {
        let visible = filtered(stations)
        if stations.isEmpty {
            ContentUnavailableView("Keine Sender gefunden", systemImage: "antenna.radiowaves.left.and.right.slash")
        } else if visible.isEmpty {
            ContentUnavailableView.search(text: filterText)
        } else {
            List {
                ForEach(visible) { station in
                    StationRow(station: station, context: visible)
                        .listRowInsets(EdgeInsets(top: 6, leading: KlangMetrics.horizontalPadding, bottom: 6, trailing: 12))
                }
            }
            .listStyle(.plain)
            .refreshable {
                await load(force: true)
            }
        }
    }

    private func load(force: Bool = false) async {
        guard let tag else { return }
        let region = onlyMyCountry
        if !force, loadedRegion == region, state.value != nil { return }
        if state.value == nil || loadedRegion != region { state = .loading }
        let country = region ? settings.radioCountryCode : nil
        let catalog = MusicCatalog.shared
        let result = await LoadState.run { try await catalog.stations(tag: tag, countryCode: country, limit: 80) }
        guard !Task.isCancelled else { return }
        state = result
        if result.value != nil { loadedRegion = region }
    }
}
