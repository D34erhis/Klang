import SwiftUI
import UniformTypeIdentifiers
import KlangCore

/// Tab „Mediathek“: Bereiche, Import und „Zuletzt hinzugefügt“.
struct LibraryView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(LocalMusicImporter.self) private var importer
    @Environment(DownloadManager.self) private var downloads
    @Environment(ToastCenter.self) private var toasts

    @State private var showsSectionEditor = false
    @State private var showsFileImporter = false

    var body: some View {
        let _ = library.revision
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                sectionList
                    .padding(.horizontal, KlangMetrics.horizontalPadding)

                if importer.isImporting || importer.statusText != nil {
                    importStatus
                        .padding(.horizontal, KlangMetrics.horizontalPadding)
                        .padding(.top, 16)
                }

                recentlyAdded
                    .padding(.top, 26)
            }
            .padding(.bottom, 24)
        }
        .navigationTitle("Mediathek")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        router.present(.newPlaylist([]))
                    } label: {
                        Label("Neue Playlist", systemImage: "music.note.list")
                    }
                    Button {
                        showsFileImporter = true
                    } label: {
                        Label("Musikdateien importieren …", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        Task { await importer.scanForNewFiles() }
                    } label: {
                        Label("Ordner „Klang Musik“ prüfen", systemImage: "arrow.clockwise")
                    }
                    Section {
                        Button {
                            router.present(.libraryTransfer)
                        } label: {
                            Label("Mediathek übertragen …", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Hinzufügen")

                Button("Bearbeiten") {
                    showsSectionEditor = true
                }
            }
        }
        .sheet(isPresented: $showsSectionEditor) {
            LibrarySectionsEditor()
        }
        .fileImporter(isPresented: $showsFileImporter, allowedContentTypes: LocalMusicImporter.importTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await importer.importFiles(urls) }
            case .failure(let error):
                toasts.showError(KlangError(error).localizedDescription)
            }
        }
    }

    // MARK: - Bereiche

    private var sectionList: some View {
        VStack(spacing: 0) {
            ForEach(settings.visibleLibrarySections) { section in
                NavigationLink(value: Route.librarySection(section)) {
                    HStack(spacing: 14) {
                        Image(systemName: section.symbolName)
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .frame(width: 30)
                        Text(section.title)
                            .font(.title3)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if let count = count(for: section), count > 0 {
                            Text("\(count)")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        if section == .downloaded && downloads.activeCount > 0 {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
                    .padding(.leading, 44)
            }
        }
    }

    private func count(for section: LibrarySection) -> Int? {
        switch section {
        case .songs: return library.libraryIDs.count
        case .favorites: return library.favoriteIDs.count
        case .downloaded: return library.downloadedFiles.count
        case .stations: return library.favoriteStationIDs.count
        default: return nil
        }
    }

    // MARK: - Import

    private var importStatus: some View {
        HStack(spacing: 12) {
            if importer.isImporting {
                ProgressView()
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
            }
            Text(importer.statusText ?? "Dateien werden importiert …")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Zuletzt hinzugefügt

    private enum AddedItem: Identifiable {
        case userPlaylist(UserPlaylist, Date)
        case saved(MusicItem, Date)
        case track(Track, Date)

        var id: String {
            switch self {
            case .userPlaylist(let playlist, _): return "u|\(playlist.playlistID.uuidString)"
            case .saved(let item, _): return "s|\(item.id)"
            case .track(let track, _): return "t|\(track.id)"
            }
        }

        var date: Date {
            switch self {
            case .userPlaylist(_, let date), .saved(_, let date), .track(_, let date): return date
            }
        }
    }

    private var addedItems: [AddedItem] {
        var items: [AddedItem] = library.allPlaylists().prefix(12).map { AddedItem.userPlaylist($0, $0.createdAt) }
        let saved = library.recentlySaved(limit: 24)
        items.append(contentsOf: saved.map { AddedItem.saved($0.item, $0.savedAt) })
        let savedAlbumIDs = Set(saved.compactMap { entry -> String? in
            if case .album(let album) = entry.item { return album.id }
            return nil
        })
        var seenAlbums = Set<String>()
        for record in library.libraryRecords().prefix(40) {
            guard let track = record.track else { continue }
            if let albumID = track.albumID {
                if savedAlbumIDs.contains(albumID) || seenAlbums.contains(albumID) { continue }
                seenAlbums.insert(albumID)
            }
            items.append(.track(track, record.addedAt))
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(24))
    }

    @ViewBuilder
    private var recentlyAdded: some View {
        let items = addedItems
        if items.isEmpty {
            emptyLibrary
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Zuletzt hinzugefügt")
                CardGrid(items: items) { item in
                    switch item {
                    case .userPlaylist(let playlist, _):
                        UserPlaylistCard(playlist: playlist)
                    case .saved(let saved, _):
                        savedCard(saved)
                    case .track(let track, _):
                        TrackCard(track: track)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func savedCard(_ item: MusicItem) -> some View {
        switch item {
        case .album(let album): AlbumCard(album: album)
        case .playlist(let playlist): PlaylistCard(playlist: playlist)
        case .artist(let artist): ArtistCard(artist: artist)
        case .station(let station): StationCard(station: station)
        case .track(let track): TrackCard(track: track)
        case .genre(let genre): GenreTile(genre: genre, height: KlangMetrics.cardWidth)
        }
    }

    /// Hinweis statt „Zuletzt hinzugefügt“, solange die Mediathek leer ist (kompakt, ohne großes Symbol).
    private var emptyLibrary: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Zuletzt hinzugefügt")
            VStack(alignment: .leading, spacing: 14) {
                Text("Hier erscheinen Songs, Alben und Playlists, sobald du sie zu deiner Mediathek hinzufügst. Über „+“ überträgst du deine Mediathek aus einem anderen Dienst oder importierst eigene Musikdateien.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        router.selectedTab = .browse
                    } label: {
                        Text("Musik entdecken")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    Button {
                        router.present(.libraryTransfer)
                    } label: {
                        Text("Übertragen")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
            .padding(.horizontal, KlangMetrics.horizontalPadding)
        }
    }
}

/// Reihenfolge und Sichtbarkeit der Mediathek-Bereiche.
struct LibrarySectionsEditor: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(settings.librarySectionOrder) { section in
                        let isHidden = settings.hiddenLibrarySections.contains(section)
                        Button {
                            if isHidden {
                                settings.hiddenLibrarySections.remove(section)
                            } else {
                                settings.hiddenLibrarySections.insert(section)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: isHidden ? "circle" : "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                                Image(systemName: section.symbolName)
                                    .foregroundStyle(.tint)
                                    .frame(width: 26)
                                Text(section.title)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .accessibilityAddTraits(isHidden ? [] : .isSelected)
                    }
                    .onMove { source, destination in
                        settings.librarySectionOrder.move(fromOffsets: source, toOffset: destination)
                    }
                } footer: {
                    Text("Wähle aus, welche Bereiche in der Mediathek erscheinen, und ziehe sie in die gewünschte Reihenfolge.")
                }

                Section {
                    Button("Standard wiederherstellen") {
                        settings.librarySectionOrder = LibrarySection.allCases
                        settings.hiddenLibrarySections = []
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Mediathek bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}
