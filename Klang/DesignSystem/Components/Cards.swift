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

/// Cover eines Radiosenders: Farbverlauf mit Sender-Logo.
struct StationArtwork: View {
    let station: RadioStation
    var cornerRadius: CGFloat = KlangMetrics.cardCorner

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                KlangGradients.seeded(station.name)
                if let url = station.faviconURL?.upgradedToHTTPS {
                    ArtworkImage(
                        url: url,
                        pointSize: side * 0.6,
                        cornerRadius: side * 0.12,
                        placeholderSymbol: "antenna.radiowaves.left.and.right",
                        placeholderSeed: station.name
                    )
                    .frame(width: side * 0.6, height: side * 0.6)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                } else {
                    VStack(spacing: side * 0.04) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: side * 0.28, weight: .semibold))
                        Text(station.name)
                            .font(.system(size: max(side * 0.1, 9), weight: .bold, design: .rounded))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, side * 0.08)
                    }
                    .foregroundStyle(.white)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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

/// Karte für automatische Mixe.
struct MixCard: View {
    let mix: SmartMix
    var showsCaption = true
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.smartMix(mix))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                MixArtwork(title: mix.title, subtitle: "Klang", gradient: KlangGradients.mix(mix), symbol: mix.symbolName)
                if showsCaption {
                    CardCaption(title: mix.title, subtitle: mix.subtitle)
                }
            }
        }
        .buttonStyle(.pressable)
    }
}

/// Karte für einen Endlos-Sender (Genre, Stimmung, Hits).
struct StationSeedCard: View {
    let seed: StationSeed
    var gradient: LinearGradient? = nil
    @Environment(PlaybackController.self) private var player

    private var resolvedGradient: LinearGradient {
        if let gradient { return gradient }
        switch seed {
        case .genre(let genre): return KlangGradients.genre(genre)
        case .mood(let mood): return KlangGradients.mood(mood)
        case .trending: return KlangGradients.linear("#FF2E5B", "#FF9F0A")
        case .artist(let artist): return KlangGradients.seeded(artist.name)
        case .track(let track): return KlangGradients.seeded(track.title)
        }
    }

    var body: some View {
        Button {
            Task { await player.playStation(seed) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                MixArtwork(title: seed.title, subtitle: "Klang Sender", gradient: resolvedGradient, symbol: "dot.radiowaves.left.and.right")
                CardCaption(title: seed.title, subtitle: seed.subtitle)
            }
        }
        .buttonStyle(.pressable)
    }
}

/// Genre-Kachel (Entdecken, Suchen).
struct GenreTile: View {
    let genre: Genre
    var height: CGFloat = 110
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.genre(genre))
        } label: {
            CategoryTileLabel(title: genre.name, symbol: genre.symbolName, gradient: KlangGradients.genre(genre), height: height)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            ItemMenuItems(item: .genre(genre))
        }
    }
}

struct MoodTile: View {
    let mood: Mood
    var height: CGFloat = 110
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            router.open(.mood(mood))
        } label: {
            CategoryTileLabel(title: mood.name, symbol: mood.symbolName, gradient: KlangGradients.mood(mood), height: height)
        }
        .buttonStyle(.pressable)
    }
}

struct CategoryTileLabel: View {
    let title: String
    let symbol: String
    let gradient: LinearGradient
    var height: CGFloat = 110

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            gradient
            Image(systemName: symbol)
                .font(.system(size: height * 0.62, weight: .bold))
                .foregroundStyle(.white.opacity(0.22))
                .rotationEffect(.degrees(18))
                .offset(x: height * 0.18, y: height * 0.1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
        .accessibilityElement(children: .combine)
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
                        ZStack {
                            KlangGradients.seeded(playlist.name)
                            Image(systemName: "music.note.list")
                                .font(.system(size: pointSize * 0.3, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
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

/// Großes Hervorhebungs-Element (Entdecken): unscharfes Cover als Hintergrund, Cover rechts.
struct HeroCard: View {
    let caption: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let action: () -> Void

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
                    ArtworkImage(url: artworkURL, pointSize: 120, cornerRadius: 0, aspectRatio: nil, placeholderSeed: title)
                        .scaleEffect(1.4)
                        .blur(radius: 28)
                        .overlay(Color.black.opacity(0.18))
                    ArtworkImage(url: artworkURL, pointSize: 220, cornerRadius: KlangMetrics.cardCorner, placeholderSeed: title)
                        .padding(18)
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                }
                .aspectRatio(1.55, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
            }
        }
        .buttonStyle(.pressable)
    }
}

/// Große quadratische Karte (Top-Tipps auf „Jetzt hören“).
struct LargeFeatureCard<Artwork: View>: View {
    let caption: String
    let title: String
    let subtitle: String
    let action: () -> Void
    @ViewBuilder let artwork: () -> Artwork

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(caption)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                artwork()
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .buttonStyle(.pressable)
    }
}
