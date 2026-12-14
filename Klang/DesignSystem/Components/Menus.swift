import SwiftUI
import KlangCore

/// In welchem Zusammenhang ein Titel-Menü angezeigt wird.
enum TrackMenuContext: Equatable {
    case standard
    /// Auf einer Albumseite („Zum Album“ entfällt).
    case album
    /// Auf einer Künstlerseite.
    case artist
    /// In einer eigenen Playlist (mit „Aus Playlist entfernen“).
    case userPlaylist(playlistID: UUID, index: Int)
    /// Im Player.
    case nowPlaying
}

/// Gemeinsame Aktionen für Alben, Playlists, Künstler:innen und Sender (lädt bei Bedarf die Titel).
@MainActor
struct ItemActions {
    let player: PlaybackController
    let library: LibraryStore
    let downloads: DownloadManager
    let toasts: ToastCenter

    var catalog: MusicCatalog { .shared }

    /// Lädt die Titel eines Elements.
    func tracks(for item: MusicItem) async -> [Track]? {
        do {
            switch item {
            case .track(let track):
                return [track]
            case .album(let album):
                if album.source == .local {
                    return library.libraryTracks(album: album.title, artist: album.artistName)
                }
                return try await catalog.albumDetail(for: album).tracks
            case .playlist(let playlist):
                return try await catalog.playlistDetail(for: playlist).tracks
            case .artist(let artist):
                return try await catalog.artistDetail(for: artist).topTracks
            case .genre(let genre):
                return try await catalog.genreContent(for: genre).hotTracks
            case .station:
                return nil
            }
        } catch {
            toasts.showError(KlangError(error).localizedDescription)
            return nil
        }
    }

    func play(_ item: MusicItem, shuffle: Bool = false) async {
        switch item {
        case .station(let station):
            player.playRadio(station)
        case .artist(let artist):
            if shuffle {
                await player.playStation(.artist(artist))
            } else if let tracks = await tracks(for: item), !tracks.isEmpty {
                player.play(tracks, shuffle: false, origin: .item(item), title: artist.name)
            }
        case .genre(let genre):
            await player.playStation(.genre(genre))
        default:
            guard let tracks = await tracks(for: item), !tracks.isEmpty else { return }
            player.play(tracks, shuffle: shuffle, origin: .item(item), title: item.title)
        }
    }

    func playNext(_ item: MusicItem) async {
        guard let tracks = await tracks(for: item), !tracks.isEmpty else { return }
        player.playNext(tracks)
    }

    func playLater(_ item: MusicItem) async {
        guard let tracks = await tracks(for: item), !tracks.isEmpty else { return }
        player.playLater(tracks)
    }

    func toggleSaved(_ item: MusicItem) async {
        if library.isSaved(item) {
            library.toggleSaved(item)
            toasts.show("Aus der Mediathek entfernt", symbol: "minus.circle")
            return
        }
        var tracks: [Track] = []
        if case .album = item {
            tracks = await self.tracks(for: item) ?? []
        }
        library.toggleSaved(item, tracks: tracks)
        toasts.show("Zur Mediathek hinzugefügt", symbol: "plus")
    }

    func download(_ item: MusicItem) async {
        guard let tracks = await tracks(for: item), !tracks.isEmpty else { return }
        if case .album = item, !library.isSaved(item) {
            library.toggleSaved(item, tracks: tracks)
        }
        downloads.download(tracks)
    }
}

/// Menüeinträge für einen Titel (Kontextmenü und „…“-Schaltfläche).
struct TrackMenuItems: View {
    let track: Track
    var context: TrackMenuContext = .standard

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        if context != .nowPlaying {
            Section {
                Button {
                    player.playNext([track])
                } label: {
                    Label("Als Nächstes spielen", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button {
                    player.playLater([track])
                } label: {
                    Label("Zuletzt spielen", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
        }

        Section {
            if library.isInLibrary(track.id) && !track.isLocal {
                Button(role: .destructive) {
                    library.removeFromLibrary([track.id])
                    toasts.show("Aus der Mediathek entfernt", symbol: "minus.circle")
                } label: {
                    Label("Aus der Mediathek entfernen", systemImage: "trash")
                }
            } else if !track.isLocal {
                Button {
                    library.addToLibrary([track])
                    toasts.show("Zur Mediathek hinzugefügt", symbol: "plus")
                } label: {
                    Label("Zur Mediathek hinzufügen", systemImage: "plus")
                }
            }
            Button {
                router.present(.addToPlaylist([track]))
            } label: {
                Label("Zu Playlist hinzufügen …", systemImage: "text.badge.plus")
            }
            Button {
                let isFavorite = library.toggleFavorite(track)
                toasts.show(isFavorite ? "Zu Lieblingssongs hinzugefügt" : "Aus Lieblingssongs entfernt", symbol: isFavorite ? "star.fill" : "star.slash")
            } label: {
                if library.isFavorite(track.id) {
                    Label("Nicht mehr favorisieren", systemImage: "star.slash")
                } else {
                    Label("Favorisieren", systemImage: "star")
                }
            }
            downloadButton
            if case .userPlaylist(let playlistID, let index) = context {
                Button(role: .destructive) {
                    if let playlist = library.playlist(id: playlistID) {
                        library.removeEntries(at: IndexSet(integer: index), from: playlist)
                    }
                } label: {
                    Label("Aus Playlist entfernen", systemImage: "minus.circle")
                }
            }
        }

        Section {
            if context != .album {
                goToAlbumButton
            }
            if context != .artist {
                goToArtistButton
            }
            Button {
                Task { await player.playStation(.track(track)) }
            } label: {
                Label("Sender erstellen", systemImage: "dot.radiowaves.left.and.right")
            }
            if let url = track.permalink {
                ShareLink(item: url, subject: Text(track.title), message: Text("\(track.title) – \(track.artistName)")) {
                    Label("Teilen …", systemImage: "square.and.arrow.up")
                }
            }
            Button {
                router.present(.trackInfo(track))
            } label: {
                Label("Titelinfos", systemImage: "info.circle")
            }
            if track.isLocal {
                Button(role: .destructive) {
                    if player.isCurrent(track) {
                        player.next()
                    }
                    library.deleteLocalTrack(track.id)
                    toasts.show("Datei gelöscht", symbol: "trash")
                } label: {
                    Label("Datei vom iPhone löschen", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var downloadButton: some View {
        if track.isLocal || track.localFileName != nil {
            EmptyView()
        } else if library.isDownloaded(track.id) {
            Button(role: .destructive) {
                library.removeDownload(track.id)
                toasts.show("Download entfernt", symbol: "trash")
            } label: {
                Label("Download entfernen", systemImage: "arrow.down.circle.fill")
            }
        } else if downloads.isDownloading(track.id) {
            Button {
                downloads.cancel(track.id)
            } label: {
                Label("Download abbrechen", systemImage: "xmark.circle")
            }
        } else if downloads.canDownload(track) {
            Button {
                downloads.download(track)
            } label: {
                Label("Laden", systemImage: "arrow.down.circle")
            }
        } else {
            Button {
                toasts.show("\(track.source.displayName) gibt diesen Titel nicht zum Download frei – Streaming ist weiterhin möglich.", symbol: "lock")
            } label: {
                Label("Download nicht freigegeben", systemImage: "lock")
            }
        }
    }

    @ViewBuilder
    private var goToAlbumButton: some View {
        if track.isLocal, let album = track.albumTitle, !album.isEmpty {
            Button {
                router.open(.localAlbum(title: album, artist: track.artistName))
            } label: {
                Label("Zum Album", systemImage: "square.stack")
            }
        } else if let albumID = track.albumID, MusicCatalog.shared.canOpen(id: albumID) {
            Button {
                router.open(.albumID(id: albumID, title: track.albumTitle ?? "Album"))
            } label: {
                Label("Zum Album", systemImage: "square.stack")
            }
        }
    }

    @ViewBuilder
    private var goToArtistButton: some View {
        if track.isLocal {
            Button {
                router.open(.localArtist(name: track.artistName))
            } label: {
                Label("Zu \(track.artistName)", systemImage: "music.mic")
            }
        } else if let artistID = track.artistID, MusicCatalog.shared.canOpen(id: artistID) {
            Button {
                router.open(.artistID(id: artistID, name: track.artistName))
            } label: {
                Label("Zu \(track.artistName)", systemImage: "music.mic")
            }
        } else {
            Button {
                router.search(track.artistName)
            } label: {
                Label("„\(track.artistName)“ suchen", systemImage: "magnifyingglass")
            }
        }
    }
}

/// Menüeinträge für Alben, Playlists, Künstler:innen, Sender und Genres.
struct ItemMenuItems: View {
    let item: MusicItem

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(AppRouter.self) private var router
    @Environment(ToastCenter.self) private var toasts

    private var actions: ItemActions {
        ItemActions(player: player, library: library, downloads: downloads, toasts: toasts)
    }

    var body: some View {
        switch item {
        case .track(let track):
            TrackMenuItems(track: track)
        case .station(let station):
            StationMenuItems(station: station)
        case .genre(let genre):
            Button {
                Task { await player.playStation(.genre(genre)) }
            } label: {
                Label("\(genre.name) Station starten", systemImage: "dot.radiowaves.left.and.right")
            }
        case .artist(let artist):
            Section {
                Button {
                    Task { await actions.play(item) }
                } label: {
                    Label("Top-Songs abspielen", systemImage: "play")
                }
                Button {
                    Task { await player.playStation(.artist(artist)) }
                } label: {
                    Label("Sender erstellen", systemImage: "dot.radiowaves.left.and.right")
                }
            }
            Section {
                saveButton(addTitle: "Zur Mediathek hinzufügen", removeTitle: "Aus der Mediathek entfernen")
                shareButton
            }
        case .album, .playlist:
            Section {
                Button {
                    Task { await actions.play(item) }
                } label: {
                    Label("Wiedergeben", systemImage: "play")
                }
                Button {
                    Task { await actions.play(item, shuffle: true) }
                } label: {
                    Label("Zufällige Wiedergabe", systemImage: "shuffle")
                }
                Button {
                    Task { await actions.playNext(item) }
                } label: {
                    Label("Als Nächstes spielen", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button {
                    Task { await actions.playLater(item) }
                } label: {
                    Label("Zuletzt spielen", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
            Section {
                saveButton(addTitle: "Zur Mediathek hinzufügen", removeTitle: "Aus der Mediathek entfernen")
                Button {
                    Task {
                        if let tracks = await actions.tracks(for: item), !tracks.isEmpty {
                            router.present(.addToPlaylist(tracks))
                        }
                    }
                } label: {
                    Label("Zu Playlist hinzufügen …", systemImage: "text.badge.plus")
                }
                if !isLocalCollection {
                    Button {
                        Task { await actions.download(item) }
                    } label: {
                        Label("Laden", systemImage: "arrow.down.circle")
                    }
                }
                shareButton
            }
            if case .album(let album) = item, let artistID = album.artistID, MusicCatalog.shared.canOpen(id: artistID) {
                Button {
                    router.open(.artistID(id: artistID, name: album.artistName))
                } label: {
                    Label("Zu \(album.artistName)", systemImage: "music.mic")
                }
            }
        }
    }

    @ViewBuilder
    private func saveButton(addTitle: String, removeTitle: String) -> some View {
        if library.isSaved(item) {
            Button(role: .destructive) {
                Task { await actions.toggleSaved(item) }
            } label: {
                Label(removeTitle, systemImage: "trash")
            }
        } else {
            Button {
                Task { await actions.toggleSaved(item) }
            } label: {
                Label(addTitle, systemImage: "plus")
            }
        }
    }

    @ViewBuilder
    private var shareButton: some View {
        if let url = permalink {
            ShareLink(item: url, subject: Text(item.title)) {
                Label("Teilen …", systemImage: "square.and.arrow.up")
            }
        }
    }

    /// Aus eigenen Dateien gebildetes Album (nicht im Katalog, nicht ladbar).
    private var isLocalCollection: Bool {
        if case .album(let album) = item { return album.source == .local }
        return false
    }

    private var permalink: URL? {
        switch item {
        case .album(let album): return album.permalink
        case .playlist(let playlist): return playlist.permalink
        case .artist(let artist): return artist.permalink
        case .track(let track): return track.permalink
        case .station(let station): return station.homepage
        case .genre: return nil
        }
    }
}

/// Menüeinträge für Radiosender.
struct StationMenuItems: View {
    let station: RadioStation

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        Button {
            player.playRadio(station)
        } label: {
            Label("Sender abspielen", systemImage: "play")
        }
        Button {
            let added = library.toggleFavoriteStation(station)
            toasts.show(added ? "Zu Lieblingssendern hinzugefügt" : "Aus Lieblingssendern entfernt", symbol: added ? "star.fill" : "star.slash")
        } label: {
            if library.isFavoriteStation(station.id) {
                Label("Aus Lieblingssendern entfernen", systemImage: "star.slash")
            } else {
                Label("Zu Lieblingssendern", systemImage: "star")
            }
        }
        if let homepage = station.homepage {
            Link(destination: homepage) {
                Label("Website des Senders", systemImage: "safari")
            }
            ShareLink(item: homepage, subject: Text(station.name)) {
                Label("Teilen …", systemImage: "square.and.arrow.up")
            }
        }
    }
}
