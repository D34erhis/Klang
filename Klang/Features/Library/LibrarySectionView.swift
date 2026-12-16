import SwiftUI
import SwiftData
import KlangCore

/// Öffnet den passenden Bereich der Mediathek.
struct LibrarySectionView: View {
    let section: LibrarySection

    var body: some View {
        switch section {
        case .playlists: LibraryPlaylistsView()
        case .artists: LibraryArtistsView()
        case .albums: LibraryAlbumsView()
        case .songs: LibraryRecordsView(kind: .songs)
        case .favorites: LibraryRecordsView(kind: .favorites)
        case .downloaded: LibraryRecordsView(kind: .offline)
        case .stations: LibraryStationsView()
        case .history: HistoryView()
        case .local: LibraryRecordsView(kind: .local)
        }
    }
}

// MARK: - Songs, Lieblingssongs, Geladen, Lokale Dateien

/// Sortierung von Titeln der Mediathek.
enum LibrarySongSort: String, CaseIterable, Identifiable {
    case recent, title, artist, album, mostPlayed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Zuletzt hinzugefügt"
        case .title: return "Titel"
        case .artist: return "Künstler:in"
        case .album: return "Album"
        case .mostPlayed: return "Meistgespielt"
        }
    }

    func sorted(_ records: [LibraryTrack]) -> [LibraryTrack] {
        func ascending(_ lhs: String, _ rhs: String) -> Bool {
            lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        switch self {
        case .recent:
            return records
        case .title:
            return records.sorted { ascending($0.title, $1.title) }
        case .artist:
            return records.sorted { $0.artistName == $1.artistName ? ascending($0.title, $1.title) : ascending($0.artistName, $1.artistName) }
        case .album:
            return records.sorted { $0.albumTitle == $1.albumTitle ? ascending($0.title, $1.title) : ascending($0.albumTitle, $1.albumTitle) }
        case .mostPlayed:
            return records.sorted { $0.playCount == $1.playCount ? ascending($0.title, $1.title) : $0.playCount > $1.playCount }
        }
    }
}

/// Titelliste der Mediathek (Songs, Lieblingssongs, offline verfügbare und importierte Titel).
struct LibraryRecordsView: View {
    enum Kind {
        case songs, favorites, offline, local

        var title: String {
            switch self {
            case .songs: return "Songs"
            case .favorites: return "Lieblingssongs"
            case .offline: return "Geladen"
            case .local: return "Auf diesem iPhone"
            }
        }
    }

    let kind: Kind
    @Query private var records: [LibraryTrack]

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .songs:
            _records = Query(filter: #Predicate<LibraryTrack> { $0.isInLibrary == true }, sort: [SortDescriptor(\LibraryTrack.addedAt, order: .reverse)])
        case .favorites:
            _records = Query(filter: #Predicate<LibraryTrack> { $0.isFavorite == true }, sort: [SortDescriptor(\LibraryTrack.favoritedAt, order: .reverse)])
        case .offline:
            _records = Query(filter: #Predicate<LibraryTrack> { $0.downloadFileName != nil || $0.localFileName != nil }, sort: [SortDescriptor(\LibraryTrack.addedAt, order: .reverse)])
        case .local:
            _records = Query(filter: #Predicate<LibraryTrack> { $0.localFileName != nil }, sort: [SortDescriptor(\LibraryTrack.addedAt, order: .reverse)])
        }
    }

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(LocalMusicImporter.self) private var importer
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts

    @State private var sort: LibrarySongSort = .recent
    @State private var filterText = ""
    @State private var pendingFileDeletion: LibraryTrack?
    @State private var confirmsRemoveAllDownloads = false
    @State private var showsFileImporter = false

    private var visibleRecords: [LibraryTrack] {
        let sorted = sort.sorted(records)
        let tokens = filterText.searchTokens
        guard !tokens.isEmpty else { return sorted }
        return sorted.filter { record in
            let haystack = "\(record.title) \(record.artistName) \(record.albumTitle)".normalizedForSearch
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    var body: some View {
        let visible = visibleRecords
        List {
            if kind == .offline {
                activeDownloadsSection
            }
            if kind == .local {
                Section {
                    localInfo
                }
            }
            if !visible.isEmpty {
                Section {
                    PlayShuffleButtons {
                        play(visible, startingAt: nil, shuffle: false)
                    } shuffle: {
                        play(visible, startingAt: nil, shuffle: true)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: KlangMetrics.horizontalPadding, bottom: 10, trailing: KlangMetrics.horizontalPadding))
                    .listRowSeparator(.hidden)

                    ForEach(visible) { record in
                        LibraryRecordRow(record: record) {
                            play(visible, startingAt: record.trackID, shuffle: false)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: KlangMetrics.horizontalPadding, bottom: 4, trailing: 8))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            trailingSwipe(for: record)
                        }
                        .swipeActions(edge: .leading) {
                            leadingSwipe(for: record)
                        }
                    }
                } footer: {
                    Text(footerText(for: visible))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if records.isEmpty && !(kind == .offline && !downloads.activeTracks.isEmpty) {
                emptyState
            } else if !records.isEmpty && visible.isEmpty {
                ContentUnavailableView.search(text: filterText)
            }
        }
        .navigationTitle(kind.title)
        .searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "In \(kind.title) suchen")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                toolbarMenu
            }
        }
        .confirmationDialog(
            "Datei löschen?",
            isPresented: Binding(get: { pendingFileDeletion != nil }, set: { if !$0 { pendingFileDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingFileDeletion
        ) { record in
            Button("„\(record.title)“ löschen", role: .destructive) {
                library.deleteLocalTrack(record.trackID)
                toasts.show("Datei gelöscht", symbol: "trash")
            }
        } message: { _ in
            Text("Die Musikdatei wird von diesem iPhone entfernt.")
        }
        .confirmationDialog("Alle Downloads entfernen?", isPresented: $confirmsRemoveAllDownloads, titleVisibility: .visible) {
            Button("Downloads entfernen", role: .destructive) {
                downloads.cancelAll()
                library.removeAllDownloads()
                toasts.show("Alle Downloads entfernt", symbol: "trash")
            }
        } message: {
            Text("Die Titel bleiben in deiner Mediathek und können später erneut geladen werden.")
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: LocalMusicImporter.importTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await importer.importFiles(urls) }
            }
        }
    }

    // MARK: Wiedergabe

    private func play(_ records: [LibraryTrack], startingAt trackID: String?, shuffle: Bool) {
        let tracks = records.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        let index = trackID.flatMap { id in tracks.firstIndex { $0.id == id } } ?? 0
        player.play(tracks, startingAt: index, shuffle: shuffle, origin: nil, title: kind.title)
    }

    // MARK: Wischaktionen

    @ViewBuilder
    private func trailingSwipe(for record: LibraryTrack) -> some View {
        switch kind {
        case .songs:
            Button(role: .destructive) {
                library.removeFromLibrary([record.trackID])
            } label: {
                Label("Entfernen", systemImage: "trash")
            }
        case .favorites:
            Button {
                if let track = record.track {
                    _ = library.toggleFavorite(track)
                }
            } label: {
                Label("Kein Favorit", systemImage: "star.slash")
            }
            .tint(.orange)
        case .offline, .local:
            if record.localFileName != nil {
                Button(role: .destructive) {
                    pendingFileDeletion = record
                } label: {
                    Label("Löschen", systemImage: "trash")
                }
            } else {
                Button(role: .destructive) {
                    library.removeDownload(record.trackID)
                } label: {
                    Label("Download entfernen", systemImage: "arrow.down.circle.dotted")
                }
            }
        }
    }

    @ViewBuilder
    private func leadingSwipe(for record: LibraryTrack) -> some View {
        if let track = record.track {
            Button {
                player.playNext([track])
                toasts.show("Wird als Nächstes gespielt", symbol: "text.line.first.and.arrowtriangle.forward")
            } label: {
                Label("Als Nächstes", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .tint(.indigo)
            if kind != .favorites {
                Button {
                    let isFavorite = library.toggleFavorite(track)
                    toasts.show(isFavorite ? "Zu Lieblingssongs hinzugefügt" : "Aus Lieblingssongs entfernt", symbol: isFavorite ? "star.fill" : "star.slash")
                } label: {
                    Label(record.isFavorite ? "Kein Favorit" : "Favorit", systemImage: record.isFavorite ? "star.slash" : "star")
                }
                .tint(.orange)
            }
        }
    }

    // MARK: Teilansichten

    @ViewBuilder
    private var activeDownloadsSection: some View {
        let active = downloads.activeTracks
        if !active.isEmpty {
            Section {
                ForEach(active) { track in
                    HStack(spacing: 12) {
                        ArtworkImage(url: track.artwork?.url(forPointSize: 44), pointSize: 44, cornerRadius: KlangMetrics.smallCorner, placeholderSeed: track.title)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .lineLimit(1)
                            if let progress = downloads.progress[track.id] {
                                ProgressView(value: progress)
                            } else {
                                Text("Wartet …")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            downloads.cancel(track.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Download abbrechen")
                    }
                }
            } header: {
                HStack {
                    Text("Wird geladen")
                    Spacer()
                    Button("Alle abbrechen") {
                        downloads.cancelAll()
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
        }
    }

    private var localInfo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Eigene Musikdateien", systemImage: "folder")
                .font(.headline)
            Text("Importiere MP3-, AAC-, ALAC-, WAV- oder FLAC-Dateien mit „+“ oder lege sie in der Dateien-App unter „Auf meinem iPhone › Music › Musik“ ab. Passende .lrc-Dateien werden als Songtexte übernommen.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    showsFileImporter = true
                } label: {
                    Label("Importieren", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await importer.scanForNewFiles() }
                } label: {
                    Label("Ordner prüfen", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                if importer.isImporting {
                    ProgressView()
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch kind {
        case .songs:
            ContentUnavailableView("Noch keine Songs", systemImage: "music.note", description: Text("Tippe bei einem Titel auf „…“ und wähle „Zur Mediathek hinzufügen“."))
        case .favorites:
            ContentUnavailableView("Keine Lieblingssongs", systemImage: "star", description: Text("Markiere Titel mit dem Stern, um sie hier zu sammeln."))
        case .offline:
            ContentUnavailableView("Nichts geladen", systemImage: "arrow.down.circle", description: Text("Lade frei lizenzierte Titel herunter, um sie ohne Internet zu hören."))
        case .local:
            Color.clear
        }
    }

    private var toolbarMenu: some View {
        Menu {
            Picker("Sortieren nach", selection: $sort) {
                ForEach(LibrarySongSort.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            if kind == .offline && !library.downloadedFiles.isEmpty {
                Divider()
                Button(role: .destructive) {
                    confirmsRemoveAllDownloads = true
                } label: {
                    Label("Alle Downloads entfernen", systemImage: "trash")
                }
            }
            if kind == .local {
                Divider()
                Button {
                    showsFileImporter = true
                } label: {
                    Label("Dateien importieren …", systemImage: "square.and.arrow.down")
                }
            }
            if !records.isEmpty {
                Divider()
                Button {
                    router.present(.addToPlaylist(visibleRecords.compactMap(\.track)))
                } label: {
                    Label("Alle zu einer Playlist hinzufügen …", systemImage: "text.badge.plus")
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sortieren und Optionen")
    }

    private func footerText(for visible: [LibraryTrack]) -> String {
        let duration = visible.reduce(0) { $0 + $1.duration }
        var text = "\(KlangFormat.trackCount(visible.count)), \(KlangFormat.longDuration(duration))"
        if kind == .offline {
            let bytes = visible.reduce(Int64(0)) { $0 + $1.downloadSize }
            if bytes > 0 {
                text += " · \(KlangFormat.fileSize(bytes))"
            }
        }
        return text
    }
}

/// Zeile für einen gespeicherten Titel (dekodiert den vollständigen Titel nur für sichtbare Zeilen).
struct LibraryRecordRow: View {
    let record: LibraryTrack
    let action: () -> Void

    var body: some View {
        if let track = record.track {
            TrackRow(track: track, showsAlbum: !record.albumTitle.isEmpty, action: action)
        } else {
            HStack(spacing: 12) {
                ArtworkImage(url: record.artworkURL, pointSize: 48, cornerRadius: KlangMetrics.smallCorner, placeholderSeed: record.title)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .lineLimit(1)
                    Text(record.artistName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .opacity(0.6)
        }
    }
}

// MARK: - Alben

/// Alben der Mediathek: gespeicherte Katalog-Alben und aus Titeln gruppierte Alben.
struct LibraryAlbumsView: View {
    enum Sort: String, CaseIterable, Identifiable {
        case recent, title, artist
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: return "Zuletzt hinzugefügt"
            case .title: return "Titel"
            case .artist: return "Künstler:in"
            }
        }
    }

    struct Entry: Identifiable {
        enum Kind {
            case saved(Album)
            case grouped(title: String, artist: String, artworkURL: URL?, trackCount: Int)
        }

        let id: String
        let kind: Kind
        let title: String
        let artist: String
        let date: Date
    }

    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @State private var sort: Sort = .recent
    @State private var filterText = ""

    private var entries: [Entry] {
        var result: [Entry] = []
        for saved in library.recentlySaved(limit: 500) {
            if case .album(let album) = saved.item {
                result.append(Entry(id: "s|\(album.id)", kind: .saved(album), title: album.title, artist: album.artistName, date: saved.savedAt))
            }
        }
        // Gespeicherte Alben anhand von Titel und Künstler:in erkennen (ohne jeden Titel zu dekodieren).
        let savedKeys = Set(result.map { "\($0.title.lowercased())|\($0.artist.lowercased())" })
        // Titel mit Gästen („Kanye West & Travis Scott“) gehören trotzdem zum gespeicherten Album:
        // bei gleichem Albumtitel entscheidet die Album-ID des Titels.
        var savedAlbumIDsByTitle: [String: Set<String>] = [:]
        for entry in result {
            if case .saved(let album) = entry.kind {
                savedAlbumIDsByTitle[album.title.lowercased(), default: []].insert(album.id)
            }
        }
        var groups: [String: (first: LibraryTrack, count: Int)] = [:]
        var order: [String] = []
        for record in library.libraryRecords() where !record.albumTitle.isEmpty {
            let titleKey = record.albumTitle.lowercased()
            let key = "\(titleKey)|\(record.artistName.lowercased())"
            if savedKeys.contains(key) { continue }
            if let ids = savedAlbumIDsByTitle[titleKey], let albumID = record.track?.albumID, ids.contains(albumID) { continue }
            if let group = groups[key] {
                groups[key] = (group.first, group.count + 1)
            } else {
                groups[key] = (record, 1)
                order.append(key)
            }
        }
        for key in order {
            guard let group = groups[key] else { continue }
            let first = group.first
            let artwork = first.track?.artwork?.url(forPointSize: KlangMetrics.cardWidth) ?? first.artworkURL
            result.append(Entry(
                id: "g|\(key)",
                kind: .grouped(title: first.albumTitle, artist: first.artistName, artworkURL: artwork, trackCount: group.count),
                title: first.albumTitle,
                artist: first.artistName,
                date: first.addedAt
            ))
        }

        let tokens = filterText.searchTokens
        if !tokens.isEmpty {
            result = result.filter { entry in
                let haystack = "\(entry.title) \(entry.artist)".normalizedForSearch
                return tokens.allSatisfy { haystack.contains($0) }
            }
        }
        switch sort {
        case .recent:
            return result.sorted { $0.date > $1.date }
        case .title:
            return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return result.sorted { $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
        }
    }

    var body: some View {
        let _ = library.revision
        let entries = self.entries
        ScrollView {
            if entries.isEmpty {
                if filterText.isEmpty {
                    ContentUnavailableView("Keine Alben", systemImage: "square.stack", description: Text("Füge Alben mit „+“ zu deiner Mediathek hinzu."))
                        .padding(.top, 60)
                } else {
                    ContentUnavailableView.search(text: filterText)
                        .padding(.top, 60)
                }
            } else {
                CardGrid(items: entries) { entry in
                    switch entry.kind {
                    case .saved(let album):
                        AlbumCard(album: album)
                    case .grouped(let title, let artist, let artworkURL, let trackCount):
                        Button {
                            router.open(.localAlbum(title: title, artist: artist))
                        } label: {
                            CardLabel(artworkURL: artworkURL, seed: title, title: title, subtitle: "\(artist) · \(KlangFormat.trackCount(trackCount))", symbol: "square.stack")
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("Alben")
        .searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "In Alben suchen")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortieren nach", selection: $sort) {
                        ForEach(Sort.allCases) { option in
                            Text(option.title).tag(option)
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

// MARK: - Künstler:innen

/// Künstler:innen der Mediathek: gefolgte Künstler:innen und alle aus gespeicherten Titeln.
struct LibraryArtistsView: View {
    struct Entry: Identifiable {
        let id: String
        let name: String
        let artist: Artist?
        let artworkURL: URL?
        let trackCount: Int
    }

    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @State private var filterText = ""

    private var entries: [Entry] {
        var byName: [String: Entry] = [:]
        for item in library.savedItems(kind: "artist") {
            guard case .artist(let artist) = item else { continue }
            byName[artist.name.lowercased()] = Entry(id: artist.id, name: artist.name, artist: artist, artworkURL: artist.artwork?.url(forPointSize: 56), trackCount: 0)
        }
        // Titel mit Gästen („Kanye West & Travis Scott“) zählen zur gespeicherten Künstlerin/zum
        // gespeicherten Künstler, statt als eigener Eintrag zu erscheinen.
        let savedNames = byName.values.map(\.name).sorted { $0.count > $1.count }
        var resolvedKeys: [String: String] = [:]
        var counts: [String: (name: String, count: Int, artwork: URL?)] = [:]
        for record in library.libraryRecords() where !record.artistName.isEmpty {
            let raw = record.artistName.lowercased()
            let key: String
            if let known = resolvedKeys[raw] {
                key = known
            } else {
                let owner = byName[raw] == nil ? savedNames.first(where: { record.artistName.containsWords(of: $0) }) : nil
                key = owner?.lowercased() ?? raw
                resolvedKeys[raw] = key
            }
            var value = counts[key] ?? (record.artistName, 0, nil)
            value.count += 1
            if value.artwork == nil { value.artwork = record.artworkURL }
            counts[key] = value
        }
        for (key, value) in counts {
            if let existing = byName[key] {
                byName[key] = Entry(id: existing.id, name: existing.name, artist: existing.artist, artworkURL: existing.artworkURL ?? value.artwork, trackCount: value.count)
            } else {
                byName[key] = Entry(id: "local|\(key)", name: value.name, artist: nil, artworkURL: value.artwork, trackCount: value.count)
            }
        }
        var result = byName.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let tokens = filterText.searchTokens
        if !tokens.isEmpty {
            result = result.filter { entry in tokens.allSatisfy { entry.name.normalizedForSearch.contains($0) } }
        }
        return result
    }

    var body: some View {
        let _ = library.revision
        let entries = self.entries
        List {
            ForEach(entries) { entry in
                Button {
                    if let artist = entry.artist {
                        router.open(.artist(artist))
                    } else {
                        router.open(.localArtist(name: entry.name))
                    }
                } label: {
                    HStack(spacing: 14) {
                        ArtworkImage(url: entry.artworkURL, pointSize: 56, placeholderSymbol: "music.mic", placeholderSeed: entry.name, isCircular: true)
                            .frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.body)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(entry.artist != nil && entry.trackCount == 0 ? "Gefolgt" : KlangFormat.trackCount(entry.trackCount))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if let artist = entry.artist {
                        ItemMenuItems(item: .artist(artist))
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty {
                if filterText.isEmpty {
                    ContentUnavailableView("Keine Künstler:innen", systemImage: "music.mic", description: Text("Folge Künstler:innen mit dem Stern oder füge Songs hinzu."))
                } else {
                    ContentUnavailableView.search(text: filterText)
                }
            }
        }
        .navigationTitle("Künstler:innen")
        .searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "In Künstler:innen suchen")
    }
}

// MARK: - Playlists

/// Eigene Playlists, gespeicherte Playlists und automatische Mixe.
struct LibraryPlaylistsView: View {
    @Query(sort: [SortDescriptor(\UserPlaylist.updatedAt, order: .reverse)]) private var playlists: [UserPlaylist]

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts

    @State private var pendingDeletion: UserPlaylist?

    var body: some View {
        let _ = library.revision
        let saved: [Playlist] = library.savedItems(kind: "playlist").compactMap { item in
            if case .playlist(let playlist) = item { return playlist }
            return nil
        }
        List {
            Section {
                Button {
                    router.present(.newPlaylist([]))
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(.tint)
                            .frame(width: 56, height: 56)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: KlangMetrics.smallCorner + 2, style: .continuous))
                        Text("Neue Playlist …")
                            .foregroundStyle(.tint)
                    }
                }
                .buttonStyle(.plain)

                ForEach(playlists) { playlist in
                    NavigationLink(value: Route.userPlaylist(playlist.playlistID)) {
                        HStack(spacing: 14) {
                            UserPlaylistCover(playlist: playlist, cornerRadius: KlangMetrics.smallCorner + 2, pointSize: 56)
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name)
                                    .lineLimit(1)
                                Text(KlangFormat.trackCount(playlist.entries.count))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            pendingDeletion = playlist
                        } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        UserPlaylistMenuItems(playlist: playlist) {
                            pendingDeletion = playlist
                        }
                    }
                }
            } header: {
                Text("Meine Playlists")
            }

            if !saved.isEmpty {
                Section {
                    ForEach(saved) { playlist in
                        NavigationLink(value: Route.playlist(playlist)) {
                            HStack(spacing: 14) {
                                ArtworkImage(url: playlist.artwork?.url(forPointSize: 56), pointSize: 56, cornerRadius: KlangMetrics.smallCorner + 2, placeholderSymbol: "music.note.list", placeholderSeed: playlist.title)
                                    .frame(width: 56, height: 56)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.title)
                                        .lineLimit(1)
                                    Text(playlist.curatorName)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .contextMenu {
                            ItemMenuItems(item: .playlist(playlist))
                        }
                    }
                } header: {
                    Text("Gespeicherte Playlists")
                }
            }

            Section {
                ForEach(SmartMix.allCases) { mix in
                    NavigationLink(value: Route.smartMix(mix)) {
                        HStack(spacing: 14) {
                            SmartMixCover(mix: mix, pointSize: 56, cornerRadius: KlangMetrics.smallCorner + 2)
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mix.title)
                                    .lineLimit(1)
                                Text(mix.subtitle)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            } header: {
                Text("Automatische Playlists")
            } footer: {
                Text("Werden aus deinen Favoriten, deiner Mediathek und deinem Hörverlauf erstellt – nur auf diesem Gerät.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Playlists")
        .confirmationDialog(
            "Playlist löschen?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { playlist in
            Button("„\(playlist.name)“ löschen", role: .destructive) {
                library.deletePlaylist(playlist)
                toasts.show("Playlist gelöscht", symbol: "trash")
            }
        } message: { _ in
            Text("Die Titel bleiben in deiner Mediathek.")
        }
    }
}

/// Menüeinträge für eigene Playlists.
struct UserPlaylistMenuItems: View {
    let playlist: UserPlaylist
    let requestDeletion: () -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        let tracks = playlist.tracks
        let origin = PlaybackOrigin.userPlaylist(id: playlist.playlistID, name: playlist.name)
        Button {
            player.play(tracks, shuffle: false, origin: origin, title: playlist.name)
        } label: {
            Label("Wiedergeben", systemImage: "play")
        }
        .disabled(tracks.isEmpty)
        Button {
            player.play(tracks, shuffle: true, origin: origin, title: playlist.name)
        } label: {
            Label("Zufällig wiedergeben", systemImage: "shuffle")
        }
        .disabled(tracks.isEmpty)
        Button {
            player.playNext(tracks)
            toasts.show("Wird als Nächstes gespielt", symbol: "text.line.first.and.arrowtriangle.forward")
        } label: {
            Label("Als Nächstes spielen", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        .disabled(tracks.isEmpty)
        Divider()
        Button {
            router.present(.editPlaylist(playlist.playlistID))
        } label: {
            Label("Bearbeiten", systemImage: "pencil")
        }
        Button {
            let copy = library.duplicatePlaylist(playlist)
            toasts.show("„\(copy.name)“ erstellt", symbol: "plus.square.on.square")
        } label: {
            Label("Duplizieren", systemImage: "plus.square.on.square")
        }
        Button(role: .destructive) {
            requestDeletion()
        } label: {
            Label("Löschen", systemImage: "trash")
        }
    }
}

// MARK: - Radiosender

struct LibraryStationsView: View {
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let _ = library.revision
        let favorites = library.favoriteStations()
        let recent: [RadioStation] = library.recentOrigins(limit: 40).compactMap { origin in
            if case .item(.station(let station)) = origin, !library.isFavoriteStation(station.id) { return station }
            return nil
        }
        List {
            if !favorites.isEmpty {
                Section("Lieblingssender") {
                    ForEach(favorites) { station in
                        StationRow(station: station, context: favorites)
                            .swipeActions {
                                Button(role: .destructive) {
                                    _ = library.toggleFavoriteStation(station)
                                } label: {
                                    Label("Entfernen", systemImage: "star.slash")
                                }
                            }
                    }
                }
            }
            if !recent.isEmpty {
                Section("Zuletzt gehört") {
                    ForEach(recent) { station in
                        StationRow(station: station, context: recent)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if favorites.isEmpty && recent.isEmpty {
                ContentUnavailableView("Keine Sender", systemImage: "antenna.radiowaves.left.and.right", description: Text("Markiere Radiosender mit dem Stern, um sie hier zu speichern."))
            }
        }
        .navigationTitle("Radiosender")
    }
}

// MARK: - Verlauf

/// Wiedergabeverlauf, nach Tagen gruppiert.
struct HistoryView: View {
    @Query private var events: [PlayEvent]

    init() {
        var descriptor = FetchDescriptor<PlayEvent>(sortBy: [SortDescriptor(\PlayEvent.playedAt, order: .reverse)])
        descriptor.fetchLimit = 500
        _events = Query(descriptor)
    }

    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @State private var confirmsClear = false

    private struct DaySection: Identifiable {
        let title: String
        var events: [PlayEvent]
        var id: String { title }
    }

    private var sections: [DaySection] {
        var result: [DaySection] = []
        for event in events {
            let title = KlangFormat.historySectionTitle(for: event.playedAt)
            if result.last?.title == title {
                result[result.count - 1].events.append(event)
            } else {
                result.append(DaySection(title: title, events: [event]))
            }
        }
        return result
    }

    var body: some View {
        List {
            if !settings.recordHistory {
                Section {
                    Label("Der Verlauf ist ausgeschaltet. Neue Wiedergaben werden nicht gespeichert.", systemImage: "pause.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Verlauf einschalten") {
                        settings.recordHistory = true
                    }
                }
            }
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.events) { event in
                        HistoryRow(event: event) {
                            play(event, in: section.events)
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                library.deletePlayEvent(event)
                            } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if events.isEmpty {
                ContentUnavailableView("Noch kein Verlauf", systemImage: "clock.arrow.circlepath", description: Text("Hier erscheinen die Titel, die du gehört hast."))
            }
        }
        .navigationTitle("Verlauf")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Löschen", role: .destructive) {
                    confirmsClear = true
                }
                .disabled(events.isEmpty)
            }
        }
        .confirmationDialog("Gesamten Verlauf löschen?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Verlauf löschen", role: .destructive) {
                library.clearHistory()
            }
        } message: {
            Text("Auch „Zuletzt gespielt“ und die darauf basierenden Empfehlungen werden zurückgesetzt.")
        }
    }

    /// Spielt den Titel und danach die übrigen Titel dieses Tages.
    private func play(_ event: PlayEvent, in dayEvents: [PlayEvent]) {
        var tracks: [Track] = []
        var startIndex = 0
        for item in dayEvents {
            guard let track = item.track else { continue }
            if item.persistentModelID == event.persistentModelID {
                startIndex = tracks.count
            }
            tracks.append(track)
        }
        guard !tracks.isEmpty else { return }
        player.play(tracks, startingAt: startIndex, origin: nil, title: "Verlauf")
    }
}

private struct HistoryRow: View {
    let event: PlayEvent
    let action: () -> Void

    var body: some View {
        if let track = event.track {
            HStack(spacing: 8) {
                TrackRow(track: track, action: action)
                Text(event.playedAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(event.title)
                .foregroundStyle(.secondary)
        }
    }
}
