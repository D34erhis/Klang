import SwiftUI
import KlangCore

/// Seite einer Katalog-Playlist.
struct PlaylistDetailView: View {
    let playlist: Playlist

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @State private var state: LoadState<PlaylistDetail> = .idle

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
                DetailHeader(title: playlist.title, subtitle: playlist.curatorName, isPlayDisabled: true, play: {}, shuffle: {}) {
                    ArtworkImage(url: playlist.artwork?.url(forPointSize: 264), pointSize: 264, cornerRadius: KlangMetrics.largeCorner, placeholderSeed: playlist.title)
                }
                LoadingView()
            }
        }
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail = state.value {
                ToolbarItem(placement: .topBarTrailing) {
                    CollectionToolbarButtons(item: .playlist(detail.playlist), tracks: detail.tracks)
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
    private func content(_ detail: PlaylistDetail) -> some View {
        let info = detail.playlist
        let origin = PlaybackOrigin.item(.playlist(info))
        VStack(spacing: 0) {
            DetailHeader(
                title: info.title,
                subtitle: info.curatorName,
                subtitleAction: curatorAction(for: info),
                meta: meta(for: info),
                notes: info.notes,
                isPlayDisabled: detail.tracks.isEmpty,
                play: { player.play(detail.tracks, shuffle: false, origin: origin, title: info.title) },
                shuffle: { player.play(detail.tracks, shuffle: true, origin: origin, title: info.title) }
            ) {
                ArtworkImage(url: info.artwork?.url(forPointSize: 264), pointSize: 264, cornerRadius: KlangMetrics.largeCorner, placeholderSeed: info.title)
            }

            if detail.tracks.isEmpty {
                ContentUnavailableView("Keine abspielbaren Titel", systemImage: "music.note.list", description: Text("Diese Playlist enthält keine frei abspielbaren Titel."))
            } else {
                Divider()
                    .padding(.leading, KlangMetrics.horizontalPadding)
                TrackListSection(tracks: detail.tracks) { index in
                    player.play(detail.tracks, startingAt: index, origin: origin, title: info.title)
                }
            }

            DetailFooter(trackCount: detail.tracks.count, totalDuration: detail.totalDuration, date: info.updatedAt, source: info.source)
        }
        .padding(.bottom, 24)
    }

    private func curatorAction(for playlist: Playlist) -> (() -> Void)? {
        guard let curatorID = playlist.curatorID, MusicCatalog.shared.canOpen(id: curatorID) else { return nil }
        let router = self.router
        return { router.open(.artistID(id: curatorID, name: playlist.curatorName)) }
    }

    private func meta(for playlist: Playlist) -> String {
        var parts: [String] = ["Playlist"]
        if let favorites = playlist.favoriteCount, favorites > 0 {
            parts.append("\(KlangFormat.compactNumber(favorites)) Favoriten")
        }
        return parts.joined(separator: " · ")
    }

    private func load(force: Bool = false) async {
        if state.value != nil && !force { return }
        if state.value == nil { state = .loading }
        let catalog = MusicCatalog.shared
        let playlist = self.playlist
        state = await LoadState.run { try await catalog.playlistDetail(for: playlist) }
    }
}
