import SwiftUI
import KlangCore

/// Eigene Playlist: Cover, Beschreibung, Titel zum Sortieren und Entfernen, Titel hinzufügen.
struct UserPlaylistView: View {
    let playlistID: UUID

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(DownloadManager.self) private var downloads
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    @State private var editMode: EditMode = .inactive
    @State private var confirmsDeletion = false
    @State private var showsSongPicker = false

    var body: some View {
        let _ = library.revision
        if let playlist = library.playlist(id: playlistID) {
            content(playlist)
        } else {
            ContentUnavailableView("Playlist nicht gefunden", systemImage: "music.note.list", description: Text("Diese Playlist wurde gelöscht."))
        }
    }

    private func origin(_ playlist: UserPlaylist) -> PlaybackOrigin {
        .userPlaylist(id: playlist.playlistID, name: playlist.name)
    }

    @ViewBuilder
    private func content(_ playlist: UserPlaylist) -> some View {
        let entries = playlist.orderedEntries
        List {
            Section {
                header(playlist, isEmpty: entries.isEmpty)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            Section {
                if editMode.isEditing || entries.isEmpty {
                    Button {
                        showsSongPicker = true
                    } label: {
                        Label("Titel hinzufügen", systemImage: "plus.circle.fill")
                            .foregroundStyle(.tint)
                    }
                }
                ForEach(Array(entries.enumerated()), id: \.element.entryID) { index, entry in
                    PlaylistEntryRow(entry: entry, index: index, playlistID: playlist.playlistID) {
                        play(playlist, from: index)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: KlangMetrics.horizontalPadding, bottom: 4, trailing: 8))
                }
                .onDelete { offsets in
                    library.removeEntries(at: offsets, from: playlist)
                }
                .onMove { source, destination in
                    library.moveEntries(in: playlist, from: source, to: destination)
                }
            } footer: {
                if !entries.isEmpty {
                    Text("\(KlangFormat.trackCount(entries.count)), \(KlangFormat.longDuration(playlist.totalDuration))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                }
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, $editMode)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "Fertig" : "Bearbeiten") {
                    withAnimation {
                        editMode = editMode.isEditing ? .inactive : .active
                    }
                }
                .fontWeight(editMode.isEditing ? .semibold : .regular)

                Menu {
                    Button {
                        showsSongPicker = true
                    } label: {
                        Label("Titel hinzufügen …", systemImage: "plus")
                    }
                    Button {
                        router.present(.editPlaylist(playlist.playlistID))
                    } label: {
                        Label("Name, Beschreibung & Cover …", systemImage: "pencil")
                    }
                    let tracks = playlist.tracks
                    let downloadable = tracks.filter(downloads.canDownload)
                    if !downloadable.isEmpty {
                        Button {
                            library.addToLibrary(downloadable)
                            downloads.download(downloadable)
                        } label: {
                            Label("Alle laden", systemImage: "arrow.down.circle")
                        }
                    }
                    if !tracks.isEmpty {
                        ShareLink(item: shareText(playlist, tracks: tracks), subject: Text(playlist.name)) {
                            Label("Titelliste teilen …", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button {
                        let copy = library.duplicatePlaylist(playlist)
                        toasts.show("„\(copy.name)“ erstellt", symbol: "plus.square.on.square")
                    } label: {
                        Label("Duplizieren", systemImage: "plus.square.on.square")
                    }
                    Divider()
                    Button(role: .destructive) {
                        confirmsDeletion = true
                    } label: {
                        Label("Playlist löschen", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Weitere Optionen")
            }
        }
        .confirmationDialog("„\(playlist.name)“ löschen?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button("Playlist löschen", role: .destructive) {
                dismiss()
                library.deletePlaylist(playlist)
                toasts.show("Playlist gelöscht", symbol: "trash")
            }
        } message: {
            Text("Die Titel bleiben in deiner Mediathek.")
        }
        .sheet(isPresented: $showsSongPicker) {
            PlaylistSongPicker(playlistID: playlist.playlistID)
        }
    }

    private func header(_ playlist: UserPlaylist, isEmpty: Bool) -> some View {
        VStack(spacing: 12) {
            UserPlaylistCover(playlist: playlist, cornerRadius: KlangMetrics.largeCorner, pointSize: 240)
                .frame(width: 240, height: 240)
                .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
                .padding(.top, 10)
                .onTapGesture {
                    router.present(.editPlaylist(playlist.playlistID))
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Cover ändern")

            VStack(spacing: 4) {
                Text(playlist.name)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                if !playlist.details.isEmpty {
                    Text(playlist.details)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
                Text("Aktualisiert: \(KlangFormat.longDate(playlist.updatedAt))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)

            if isEmpty {
                Button {
                    showsSongPicker = true
                } label: {
                    Label("Titel hinzufügen", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FilledPillButtonStyle())
                .padding(.horizontal, KlangMetrics.horizontalPadding)
            } else {
                PlayShuffleButtons {
                    play(playlist, from: 0, shuffle: false)
                } shuffle: {
                    play(playlist, from: nil, shuffle: true)
                }
                .padding(.horizontal, KlangMetrics.horizontalPadding)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 14)
    }

    private func play(_ playlist: UserPlaylist, from entryIndex: Int?, shuffle: Bool = false) {
        var tracks: [Track] = []
        var startIndex = 0
        for (index, entry) in playlist.orderedEntries.enumerated() {
            guard let track = entry.track else { continue }
            if index == entryIndex { startIndex = tracks.count }
            tracks.append(track)
        }
        guard !tracks.isEmpty else { return }
        player.play(tracks, startingAt: startIndex, shuffle: shuffle, origin: origin(playlist), title: playlist.name)
    }

    private func shareText(_ playlist: UserPlaylist, tracks: [Track]) -> String {
        var lines = ["\(playlist.name) – Playlist aus Klang", ""]
        for (index, track) in tracks.enumerated() {
            var line = "\(index + 1). \(track.title) – \(track.artistName)"
            if let link = track.permalink { line += " (\(link.absoluteString))" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}

/// Zeile eines Playlist-Eintrags.
private struct PlaylistEntryRow: View {
    let entry: PlaylistEntry
    let index: Int
    let playlistID: UUID
    let action: () -> Void

    var body: some View {
        if let track = entry.track {
            TrackRow(track: track, menuContext: .userPlaylist(playlistID: playlistID, index: index), action: action)
        } else {
            Text(entry.title)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Titel hinzufügen

/// Auswahl von Titeln aus Mediathek oder Katalog, um sie einer Playlist hinzuzufügen.
struct PlaylistSongPicker: View {
    let playlistID: UUID

    enum Scope: String, CaseIterable, Identifiable {
        case library, catalog
        var id: String { rawValue }
        var title: String { self == .library ? "Mediathek" : "Katalog" }
    }

    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var scope: Scope = .library
    @State private var query = ""
    @State private var catalogResults: LoadState<[Track]> = .idle
    @State private var addedIDs: Set<String> = []

    private var playlist: UserPlaylist? { library.playlist(id: playlistID) }

    private var libraryTracks: [Track] {
        let tokens = query.searchTokens
        let records = library.libraryRecords().filter { record in
            guard !tokens.isEmpty else { return true }
            let haystack = "\(record.title) \(record.artistName) \(record.albumTitle)".normalizedForSearch
            return tokens.allSatisfy { haystack.contains($0) }
        }
        return records.prefix(300).compactMap(\.track)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Quelle", selection: $scope) {
                        ForEach(Scope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                }

                switch scope {
                case .library:
                    let tracks = libraryTracks
                    if tracks.isEmpty {
                        Text(query.isEmpty ? "Deine Mediathek ist leer." : "Keine Treffer in der Mediathek.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(tracks) { track in
                        pickerRow(track)
                    }
                case .catalog:
                    catalogSection
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: scope == .library ? "Mediathek durchsuchen" : "Songs suchen")
            .task(id: CatalogQuery(scope: scope, text: query)) {
                await searchCatalog()
            }
            .navigationTitle("Titel hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .onAppear {
            addedIDs = Set(playlist?.entries.map(\.trackID) ?? [])
        }
    }

    private struct CatalogQuery: Equatable {
        let scope: Scope
        let text: String
    }

    @ViewBuilder
    private var catalogSection: some View {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            Text("Gib einen Suchbegriff ein, um im Katalog zu suchen.")
                .foregroundStyle(.secondary)
        } else {
            switch catalogResults {
            case .idle, .loading:
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowSeparator(.hidden)
            case .failed(let message):
                Text(message)
                    .foregroundStyle(.secondary)
            case .loaded(let tracks):
                if tracks.isEmpty {
                    Text("Keine Songs gefunden.")
                        .foregroundStyle(.secondary)
                }
                ForEach(tracks) { track in
                    pickerRow(track)
                }
            }
        }
    }

    private func pickerRow(_ track: Track) -> some View {
        let isAdded = addedIDs.contains(track.id)
        return HStack(spacing: 12) {
            ArtworkImage(url: track.artwork?.url(forPointSize: 44), pointSize: 44, cornerRadius: KlangMetrics.smallCorner, placeholderSeed: track.albumTitle ?? track.title)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .lineLimit(1)
                Text(track.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                guard let playlist else { return }
                library.addTracks([track], to: playlist)
                addedIDs.insert(track.id)
            } label: {
                Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isAdded ? "Hinzugefügt" : "Hinzufügen")
        }
    }

    private func searchCatalog() async {
        guard scope == .catalog else { return }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            catalogResults = .idle
            return
        }
        catalogResults = .loading
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        let options = SearchOptions(sources: settings.enabledSources, category: .songs, sort: .relevance)
        let results = await MusicCatalog.shared.search(text, options: options)
        guard !Task.isCancelled else { return }
        catalogResults = .loaded(results.tracks)
    }
}
