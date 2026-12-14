import SwiftUI
import KlangCore

/// Album aus Titeln der Mediathek (z. B. importierte Dateien oder einzelne gespeicherte Songs).
struct LocalAlbumView: View {
    let title: String
    let artist: String

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        let _ = library.revision
        let tracks = library.libraryTracks(album: title, artist: artist)
        // Eigene Alben werden mit der Quelle „lokal“ gemerkt, damit „Zuletzt gespielt“ wieder hierher führt.
        let origin = PlaybackOrigin.item(.album(Album(source: .local, sourceID: "\(artist)|\(title)", title: title, artistName: artist, artwork: tracks.first?.artwork)))
        ScrollView {
            VStack(spacing: 0) {
                DetailHeader(
                    title: title,
                    subtitle: artist,
                    subtitleAction: { router.open(.localArtist(name: artist)) },
                    meta: meta(for: tracks),
                    isPlayDisabled: tracks.isEmpty,
                    play: { player.play(tracks, shuffle: false, origin: origin, title: title) },
                    shuffle: { player.play(tracks, shuffle: true, origin: origin, title: title) }
                ) {
                    ArtworkImage(url: tracks.first?.artwork?.url(forPointSize: 264), pointSize: 264, cornerRadius: KlangMetrics.largeCorner, placeholderSymbol: "square.stack", placeholderSeed: title)
                }

                if tracks.isEmpty {
                    ContentUnavailableView("Keine Titel", systemImage: "square.stack", description: Text("Von diesem Album ist nichts mehr in deiner Mediathek."))
                } else {
                    Divider()
                        .padding(.leading, KlangMetrics.horizontalPadding)
                    TrackListSection(
                        tracks: tracks,
                        numbered: true,
                        showsArtist: tracks.contains { $0.artistName != artist },
                        menuContext: .album
                    ) { index in
                        player.play(tracks, startingAt: index, origin: origin, title: title)
                    }
                    DetailFooter(
                        trackCount: tracks.count,
                        totalDuration: tracks.compactMap(\.duration).reduce(0, +),
                        date: tracks.compactMap(\.releaseDate).first,
                        source: tracks.first?.source,
                        license: tracks.first?.license
                    )
                }

                if let albumID = tracks.compactMap(\.albumID).first, MusicCatalog.shared.canOpen(id: albumID) {
                    Button {
                        router.open(.albumID(id: albumID, title: title))
                    } label: {
                        Label("Vollständiges Album ansehen", systemImage: "square.stack")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FilledPillButtonStyle())
                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func meta(for tracks: [Track]) -> String {
        var parts: [String] = []
        if let genre = tracks.compactMap(\.genre).first(where: { !$0.isEmpty }) { parts.append(genre) }
        if let year = tracks.compactMap(\.year).first { parts.append(String(year)) }
        if tracks.contains(where: \.isLocal) { parts.append("Eigene Datei") }
        return parts.joined(separator: " · ")
    }
}

/// Künstler:in aus Titeln der Mediathek.
struct LocalArtistView: View {
    let name: String

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    private struct AlbumGroup: Identifiable {
        let title: String
        let artworkURL: URL?
        let count: Int
        var id: String { title }
    }

    var body: some View {
        let _ = library.revision
        let tracks = library.libraryTracks(artist: name)
        let albums = albumGroups(tracks)
        let catalogArtistID = tracks.compactMap(\.artistID).first { MusicCatalog.shared.canOpen(id: $0) }
        ScrollView {
            VStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
                VStack(spacing: 12) {
                    ArtworkImage(url: tracks.first?.artwork?.url(forPointSize: 180), pointSize: 180, placeholderSymbol: "music.mic", placeholderSeed: name, isCircular: true)
                        .frame(width: 180, height: 180)
                        .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
                    Text(name)
                        .font(.title.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("\(KlangFormat.trackCount(tracks.count)) in deiner Mediathek")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    PlayShuffleButtons(isDisabled: tracks.isEmpty) {
                        player.play(tracks, shuffle: false, title: name)
                    } shuffle: {
                        player.play(tracks, shuffle: true, title: name)
                    }
                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                    if let catalogArtistID {
                        Button {
                            router.open(.artistID(id: catalogArtistID, name: name))
                        } label: {
                            Label("Künstlerseite im Katalog", systemImage: "music.mic")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

                if !albums.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Alben")
                        HorizontalShelf(items: albums) { album in
                            Button {
                                router.open(.localAlbum(title: album.title, artist: name))
                            } label: {
                                CardLabel(artworkURL: album.artworkURL, seed: album.title, title: album.title, subtitle: KlangFormat.trackCount(album.count), symbol: "square.stack")
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                }

                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeader(title: "Songs")
                        TrackListSection(tracks: tracks, showsArtist: false, menuContext: .artist) { index in
                            player.play(tracks, startingAt: index, title: name)
                        }
                    }
                } else {
                    ContentUnavailableView("Keine Titel", systemImage: "music.mic", description: Text("Von \(name) ist nichts in deiner Mediathek."))
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func albumGroups(_ tracks: [Track]) -> [AlbumGroup] {
        var order: [String] = []
        var counts: [String: (artwork: URL?, count: Int)] = [:]
        for track in tracks {
            guard let album = track.albumTitle, !album.isEmpty else { continue }
            if let existing = counts[album] {
                counts[album] = (existing.artwork ?? track.artwork?.url(forPointSize: KlangMetrics.cardWidth), existing.count + 1)
            } else {
                counts[album] = (track.artwork?.url(forPointSize: KlangMetrics.cardWidth), 1)
                order.append(album)
            }
        }
        return order.compactMap { title in
            counts[title].map { AlbumGroup(title: title, artworkURL: $0.artwork, count: $0.count) }
        }
    }
}
