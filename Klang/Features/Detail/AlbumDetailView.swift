import SwiftUI
import KlangCore

/// Albumseite: Cover, Titel, Künstler:in, Titelliste, „Mehr von …“.
struct AlbumDetailView: View {
    private let initialAlbum: Album?
    private let albumID: String
    private let fallbackTitle: String

    init(album: Album) {
        initialAlbum = album
        albumID = album.id
        fallbackTitle = album.title
    }

    init(albumID: String, title: String) {
        initialAlbum = nil
        self.albumID = albumID
        fallbackTitle = title
    }

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @State private var state: LoadState<AlbumDetail> = .idle

    var body: some View {
        ScrollView {
            switch state {
            case .loaded(let detail):
                content(detail)
            case .failed(let message):
                ErrorStateView(message: message) {
                    await load(force: true)
                }
            case .idle, .loading:
                if let album = initialAlbum {
                    DetailHeader(title: album.title, subtitle: album.artistName, isPlayDisabled: true, play: {}, shuffle: {}) {
                        ArtworkImage(url: album.artwork?.url(forPointSize: 264), pointSize: 264, cornerRadius: KlangMetrics.largeCorner, placeholderSeed: album.title)
                    }
                }
                LoadingView()
            }
        }
        .navigationTitle(state.value?.album.title ?? fallbackTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail = state.value {
                ToolbarItem(placement: .topBarTrailing) {
                    CollectionToolbarButtons(item: .album(detail.album), tracks: detail.tracks)
                }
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
    private func content(_ detail: AlbumDetail) -> some View {
        let album = detail.album
        let origin = PlaybackOrigin.item(.album(album))
        VStack(spacing: 0) {
            DetailHeader(
                title: album.title,
                subtitle: album.artistName,
                subtitleAction: artistAction(for: album),
                meta: meta(for: album),
                notes: album.notes,
                isPlayDisabled: detail.tracks.isEmpty,
                play: { player.play(detail.tracks, shuffle: false, origin: origin, title: album.title) },
                shuffle: { player.play(detail.tracks, shuffle: true, origin: origin, title: album.title) }
            ) {
                ArtworkImage(url: album.artwork?.url(forPointSize: 264), pointSize: 264, cornerRadius: KlangMetrics.largeCorner, placeholderSeed: album.title)
            }

            if detail.tracks.isEmpty {
                ContentUnavailableView("Keine abspielbaren Titel", systemImage: "music.note", description: Text("Dieses Album enthält keine frei abspielbaren Titel."))
            } else {
                Divider()
                    .padding(.leading, KlangMetrics.horizontalPadding)
                TrackListSection(
                    tracks: detail.tracks,
                    numbered: true,
                    showsArtist: detail.tracks.contains { $0.artistName != album.artistName },
                    menuContext: .album
                ) { index in
                    player.play(detail.tracks, startingAt: index, origin: origin, title: album.title)
                }
            }

            DetailFooter(
                trackCount: detail.tracks.count,
                totalDuration: detail.totalDuration,
                date: album.releaseDate,
                source: album.source,
                license: album.license ?? detail.tracks.first?.license
            )

            if !detail.moreByArtist.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Mehr von \(album.artistName)") {
                        router.open(.albums(title: "Mehr von \(album.artistName)", albums: detail.moreByArtist))
                    }
                    HorizontalShelf(items: detail.moreByArtist) { other in
                        AlbumCard(album: other, showsArtist: false)
                    }
                }
                .padding(.vertical, 16)
            }
        }
        .padding(.bottom, 24)
    }

    private func artistAction(for album: Album) -> (() -> Void)? {
        guard let artistID = album.artistID, MusicCatalog.shared.canOpen(id: artistID) else { return nil }
        let router = self.router
        return { router.open(.artistID(id: artistID, name: album.artistName)) }
    }

    private func meta(for album: Album) -> String {
        var parts: [String] = []
        if let genre = album.genre, !genre.isEmpty { parts.append(genre) }
        if let year = album.year { parts.append(String(year)) }
        if album.kind != .album { parts.append(album.kind.displayName) }
        return parts.joined(separator: " · ")
    }

    private func load(force: Bool = false) async {
        if state.value != nil && !force { return }
        if state.value == nil { state = .loading }
        let catalog = MusicCatalog.shared
        if let album = initialAlbum {
            state = await LoadState.run { try await catalog.albumDetail(for: album) }
        } else {
            let id = albumID
            state = await LoadState.run { try await catalog.albumDetail(id: id) }
        }
    }
}
