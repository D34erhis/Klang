import SwiftUI
import UIKit
import KlangCore

/// Cover mit Titel und Untertitel (Grundbaustein aller Karten).
struct CardLabel: View {
    let artworkURL: URL?
    var seed: String = ""
    let title: String
    var subtitle: String? = nil
    var pointSize: CGFloat = KlangMetrics.cardWidth
    var circular = false
    var symbol = "music.note"

    var body: some View {
        VStack(alignment: circular ? .center : .leading, spacing: 6) {
            ArtworkImage(
                url: artworkURL,
                pointSize: pointSize,
                cornerRadius: KlangMetrics.cardCorner,
                placeholderSymbol: symbol,
                placeholderSeed: seed.isEmpty ? title : seed,
                isCircular: circular
            )
            CardCaption(title: title, subtitle: subtitle, centered: circular)
        }
        .frame(maxWidth: .infinity, alignment: circular ? .center : .leading)
    }
}

struct CardCaption: View {
    let title: String
    var subtitle: String?
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 1) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

struct AlbumCard: View {
    let album: Album
    var showsArtist = true
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            if album.source == .local {
                router.open(.localAlbum(title: album.title, artist: album.artistName))
            } else {
                router.open(.album(album))
            }
        } label: {
            CardLabel(
                artworkURL: album.artwork?.url(forPointSize: KlangMetrics.cardWidth),
                seed: album.title,
                title: album.title,
                subtitle: showsArtist ? album.artistName : [album.kind.displayName, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "),
                symbol: "square.stack"
            )
        }
        .buttonStyle(.pressable)
        .contextMenu {
            ItemMenuItems(item: .album(album))
        }
    }
}

struct PlaylistCard: View {
    let playlist: Playlist
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.playlist(playlist))
        } label: {
            CardLabel(
                artworkURL: playlist.artwork?.url(forPointSize: KlangMetrics.cardWidth),
                seed: playlist.title,
                title: playlist.title,
                subtitle: playlist.curatorName,
                symbol: "music.note.list"
            )
        }
        .buttonStyle(.pressable)
        .contextMenu {
            ItemMenuItems(item: .playlist(playlist))
        }
    }
}

struct ArtistCard: View {
    let artist: Artist
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.artist(artist))
        } label: {
            CardLabel(
                artworkURL: artist.artwork?.url(forPointSize: KlangMetrics.cardWidth),
                seed: artist.name,
                title: artist.name,
                subtitle: artist.followerCount.map(KlangFormat.followers),
                circular: true,
                symbol: "music.mic"
            )
        }
        .buttonStyle(.pressable)
        .contextMenu {
            ItemMenuItems(item: .artist(artist))
        }
    }
}

/// Einzelner Titel als Karte (Tippen spielt ab).
struct TrackCard: View {
    let track: Track
    var queue: [Track]? = nil
    var origin: PlaybackOrigin? = nil
    @Environment(PlaybackController.self) private var player

    var body: some View {
        Button {
            let list = queue ?? [track]
            let index = list.firstIndex(where: { $0.id == track.id }) ?? 0
            player.play(list, startingAt: index, origin: origin)
        } label: {
            CardLabel(
                artworkURL: track.artwork?.url(forPointSize: KlangMetrics.cardWidth),
                seed: track.albumTitle ?? track.title,
                title: track.title,
                subtitle: track.artistName
            )
            .overlay(alignment: .topTrailing) {
                if player.isCurrent(track) {
                    NowPlayingIndicator(isAnimating: player.isPlaying, style: AnyShapeStyle(.white))
                        .padding(8)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(8)
                }
            }
        }
        .buttonStyle(.pressable)
        .contextMenu {
            TrackMenuItems(track: track)
        } preview: {
            TrackPreview(track: track)
        }
    }
}

/// Cover eines Radiosenders: Sender-Logo vor einer unscharfen, vergrößerten Fassung
/// desselben Logos – so passen die Farben immer zum Sender.
struct StationArtwork: View {
    let station: RadioStation
    var cornerRadius: CGFloat = KlangMetrics.cardCorner

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Color(uiColor: .systemGray5)
                if let url = station.faviconURL?.upgradedToHTTPS {
                    PipelineImage(url: url, pointSize: side * 0.66)
                        .scaleEffect(1.5)
                        .blur(radius: max(side * 0.1, 4))
                        .overlay(Color.black.opacity(0.06))
                    ArtworkImage(
                        url: url,
                        pointSize: side * 0.66,
                        cornerRadius: side * 0.14,
                        placeholderSymbol: "antenna.radiowaves.left.and.right"
                    )
                    .frame(width: side * 0.66, height: side * 0.66)
                    .shadow(color: .black.opacity(0.16), radius: max(side * 0.04, 2), y: max(side * 0.015, 1))
                } else {
                    VStack(spacing: side * 0.05) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: side * 0.26, weight: .semibold))
                        if side > 90 {
                            Text(station.name)
                                .font(.system(size: max(side * 0.09, 9), weight: .bold))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, side * 0.08)
                        }
                    }
                    .foregroundStyle(Color(uiColor: .systemGray))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }
}

struct StationCard: View {
    let station: RadioStation
    var context: [RadioStation] = []
    @Environment(PlaybackController.self) private var player

    var body: some View {
        Button {
            player.playRadio(station, context: context)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                StationArtwork(station: station)
                    .overlay(alignment: .bottomTrailing) {
                        if player.isCurrent(station) {
                            NowPlayingIndicator(isAnimating: player.isPlaying, style: AnyShapeStyle(.white))
                                .padding(8)
                                .background(.black.opacity(0.45), in: Circle())
                                .padding(8)
                        }
                    }
                CardCaption(title: station.name, subtitle: station.subtitle)
            }
        }
        .buttonStyle(.pressable)
        .contextMenu {
            StationMenuItems(station: station)
        }
    }
}

/// Karte für automatische Mixe (Cover aus den enthaltenen Titeln).
struct MixCard: View {
    let mix: SmartMix
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.smartMix(mix))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                SmartMixCover(mix: mix)
                CardCaption(title: mix.title, subtitle: mix.subtitle)
            }
        }
        .buttonStyle(.pressable)
    }
}

/// Karte für einen Endlos-Sender (Genre, Stimmung, Hits, Künstler:in).
struct StationSeedCard: View {
    let seed: StationSeed
    var pointSize: CGFloat = KlangMetrics.cardWidth
    @Environment(PlaybackController.self) private var player

    var body: some View {
        Button {
            Task { await player.playStation(seed) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                StationSeedCover(seed: seed, pointSize: pointSize)
                CardCaption(title: seed.title, subtitle: seed.subtitle)
            }
        }
        .buttonStyle(.pressable)
    }
}

/// Genre-Kachel mit echtem Cover (Entdecken, Suchen).
struct GenreTile: View {
    let genre: Genre
    var height: CGFloat = 110
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.genre(genre))
        } label: {
            CategoryTile(title: genre.name, key: .genre(genre), baseColor: Color(hex: genre.gradientStartHex), height: height)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            ItemMenuItems(item: .genre(genre))
        }
    }
}

/// Stimmungs- bzw. Aktivitäts-Kachel mit echtem Cover.
struct MoodTile: View {
    let mood: Mood
    var height: CGFloat = 110
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.mood(mood))
        } label: {
            CategoryTile(title: mood.name, key: .mood(mood), baseColor: Color(hex: mood.gradientStartHex), height: height)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - Eigene Playlists

/// Cover einer eigenen Playlist: eigenes Bild, Mosaik aus Titel-Covern oder Farbverlauf.
struct UserPlaylistCover: View {
    let playlist: UserPlaylist
    var cornerRadius: CGFloat = KlangMetrics.cardCorner
    var pointSize: CGFloat = KlangMetrics.cardWidth

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = PlaylistCoverCache.image(for: playlist) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    let urls = playlist.mosaicArtworkURLs
                    if urls.count >= 4 {
                        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                            GridRow {
                                mosaicTile(urls[0])
                                mosaicTile(urls[1])
                            }
                            GridRow {
                                mosaicTile(urls[2])
                                mosaicTile(urls[3])
                            }
                        }
                    } else if let first = urls.first {
                        ArtworkImage(url: first, pointSize: pointSize, cornerRadius: 0, placeholderSeed: playlist.name)
                    } else {
                        ArtworkPlaceholder(symbol: "music.note.list")
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
    }

    private func mosaicTile(_ url: URL) -> some View {
        ArtworkImage(url: url, pointSize: pointSize / 2, cornerRadius: 0, placeholderSeed: playlist.name)
    }
}

/// Zwischenspeicher für eigene Playlist-Cover (verhindert erneutes Dekodieren).
@MainActor
enum PlaylistCoverCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for playlist: UserPlaylist) -> UIImage? {
        let key = "\(playlist.playlistID.uuidString)-\(playlist.updatedAt.timeIntervalSince1970)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let data = playlist.coverImageData,
              let image = ImagePipeline.downsample(data: data, maxPixelSize: 900) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

struct UserPlaylistCard: View {
    let playlist: UserPlaylist
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.userPlaylist(playlist.playlistID))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                UserPlaylistCover(playlist: playlist)
                CardCaption(title: playlist.name, subtitle: KlangFormat.trackCount(playlist.entries.count))
            }
        }
        .buttonStyle(.pressable)
    }
}

/// Karte für „Zuletzt gespielt“.
struct OriginCard: View {
    let origin: PlaybackOrigin
    @Environment(LibraryStore.self) private var library

    var body: some View {
        switch origin {
        case .item(let item):
            switch item {
            case .album(let album): AlbumCard(album: album)
            case .playlist(let playlist): PlaylistCard(playlist: playlist)
            case .artist(let artist): ArtistCard(artist: artist)
            case .station(let station): StationCard(station: station)
            case .track(let track): TrackCard(track: track)
            case .genre(let genre): StationSeedCard(seed: .genre(genre))
            }
        case .userPlaylist(let id, let name):
            if let playlist = library.playlist(id: id) {
                UserPlaylistCard(playlist: playlist)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ArtworkPlaceholder(symbol: "music.note.list", seed: name)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.cardCorner, style: .continuous))
                    CardCaption(title: name, subtitle: "Gelöscht")
                }
                .opacity(0.5)
            }
        case .smartMix(let mix):
            MixCard(mix: mix)
        case .stationSeed(let seed):
            StationSeedCard(seed: seed)
        }
    }
}

// MARK: - Große Karten

/// Großes Hervorhebungs-Element (Entdecken, Radio): unscharfes Cover als Hintergrund, Cover rechts.
struct HeroCard<Artwork: View>: View {
    let caption: String
    let title: String
    let subtitle: String
    let backgroundURL: URL?
    let action: () -> Void
    @ViewBuilder let artwork: () -> Artwork

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(caption.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                ZStack(alignment: .trailing) {
                    Color(uiColor: .systemGray5)
                    PipelineImage(url: backgroundURL, pointSize: 120)
                        .scaleEffect(1.4)
                        .blur(radius: 28)
                        .overlay(Color.black.opacity(0.18))
                    artwork()
                        .padding(18)
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                }
                .aspectRatio(1.55, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.pressable)
    }
}

extension HeroCard where Artwork == ArtworkImage {
    /// Hervorhebung mit einem einzelnen Cover (Album, Playlist).
    init(caption: String, title: String, subtitle: String, artworkURL: URL?, action: @escaping () -> Void) {
        self.init(caption: caption, title: title, subtitle: subtitle, backgroundURL: artworkURL, action: action) {
            ArtworkImage(url: artworkURL, pointSize: 220, cornerRadius: KlangMetrics.cardCorner, placeholderSeed: title)
        }
    }
}

/// Breite Sender-Karte oben im Radio-Tab (wie die großen Sender-Karten in Apple Music).
struct StationHeroCard: View {
    let seed: StationSeed
    var caption = "Klang Sender"
    @Environment(PlaybackController.self) private var player

    var body: some View {
        CoverPreviewReader(.station(seed)) { preview in
            HeroCard(
                caption: caption,
                title: seed.title,
                subtitle: preview?.featuring ?? seed.subtitle,
                backgroundURL: preview?.artworks.first?.url(forPointSize: 120),
                action: { Task { await player.playStation(seed) } }
            ) {
                ArtworkMosaic(artworks: preview?.artworks ?? [], pointSize: 220, placeholderSymbol: "dot.radiowaves.left.and.right")
                    .overlay(alignment: .bottomLeading) {
                        StationBadge()
                            .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.cardCorner, style: .continuous))
            }
        }
    }
}

