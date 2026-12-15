import SwiftUI
import KlangCore

/// Animierte Balken für den gerade laufenden Titel.
struct NowPlayingIndicator: View {
    var isAnimating: Bool
    var style: AnyShapeStyle = AnyShapeStyle(.tint)
    var barCount = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isAnimating || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<barCount, id: \.self) { index in
                    let phase = time * (4.2 + Double(index) * 1.3) + Double(index) * 1.7
                    let level = isAnimating && !reduceMotion ? 0.3 + 0.7 * abs(sin(phase)) : [0.45, 0.8, 0.6, 0.35][index % 4]
                    Capsule()
                        .fill(style)
                        .frame(width: 2.6)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .scaleEffect(x: 1, y: level, anchor: .bottom)
                }
            }
        }
        .frame(width: 18, height: 14)
        .accessibilityLabel(isAnimating ? "Wird abgespielt" : "Pausiert")
    }
}

/// Zeile für einen Titel in Listen.
struct TrackRow: View {
    enum Leading {
        case artwork
        /// Cover mit Chart-Platz daneben (wie die Charts in Apple Music).
        case rankedArtwork(Int)
        case number(Int?)
        case none
    }

    let track: Track
    var leading: Leading = .artwork
    var showsArtist = true
    var showsAlbum = false
    var showsDuration = false
    var menuContext: TrackMenuContext = .standard
    let action: () -> Void

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads

    private var isCurrent: Bool { player.isCurrent(track) }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    leadingView
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(track.title)
                                .font(.body)
                                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                                .lineLimit(1)
                            if track.isExplicit {
                                ExplicitBadge()
                            }
                        }
                        if let subtitle {
                            HStack(spacing: 4) {
                                statusIcon
                                Text(subtitle)
                                    .lineLimit(1)
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if showsDuration, let duration = track.duration {
                        Text(KlangFormat.duration(duration))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                TrackMenuItems(track: track, context: menuContext)
            } label: {
                // Feste Farbe statt `.secondary`: sonst wird der Knopf blass in der Akzentfarbe gezeichnet.
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                    .frame(width: 30, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Weitere Optionen")
        }
        .padding(.vertical, 2)
        .contextMenu {
            TrackMenuItems(track: track, context: menuContext)
        } preview: {
            TrackPreview(track: track)
        }
    }

    private var subtitle: String? {
        var parts: [String] = []
        if showsArtist { parts.append(track.artistName) }
        if showsAlbum, let album = track.albumTitle, !album.isEmpty { parts.append(album) }
        if parts.isEmpty {
            if let progress = downloads.progress[track.id] {
                return "Wird geladen … \(Int(progress * 100)) %"
            }
            return nil
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var statusIcon: some View {
        if downloads.progress[track.id] != nil {
            Image(systemName: "arrow.down.circle.dotted")
                .imageScale(.small)
                .symbolEffect(.pulse)
        } else if library.isDownloaded(track.id) || track.isLocal {
            Image(systemName: "arrow.down.circle.fill")
                .imageScale(.small)
        }
        if library.isFavorite(track.id) {
            Image(systemName: "star.fill")
                .imageScale(.small)
                .foregroundStyle(.tint)
        }
    }

    private var rowArtwork: some View {
        ArtworkImage(
            url: track.artwork?.url(forPointSize: 48),
            pointSize: 48,
            cornerRadius: KlangMetrics.smallCorner,
            placeholderSeed: track.albumTitle ?? track.title
        )
        .frame(width: 48, height: 48)
        .overlay {
            if isCurrent {
                RoundedRectangle(cornerRadius: KlangMetrics.smallCorner, style: .continuous)
                    .fill(.black.opacity(0.45))
                NowPlayingIndicator(isAnimating: player.isPlaying, style: AnyShapeStyle(.white))
            }
        }
    }

    @ViewBuilder
    private var leadingView: some View {
        switch leading {
        case .artwork:
            rowArtwork
        case .rankedArtwork(let rank):
            HStack(spacing: 12) {
                rowArtwork
                Text("\(rank)")
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .frame(minWidth: 18, alignment: .center)
            }
        case .number(let number):
            ZStack {
                if isCurrent {
                    NowPlayingIndicator(isAnimating: player.isPlaying)
                } else {
                    Text(number.map(String.init) ?? "–")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 26)
        case .none:
            EmptyView()
        }
    }
}

/// „E“-Kennzeichnung für explizite Inhalte.
struct ExplicitBadge: View {
    var body: some View {
        Text("E")
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .frame(width: 13, height: 13)
            .background(Color.secondary, in: RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            .accessibilityLabel("Explizit")
    }
}

/// Vorschau beim langen Drücken.
struct TrackPreview: View {
    let track: Track

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ArtworkImage(url: track.artwork?.url(forPointSize: 260), pointSize: 260, cornerRadius: KlangMetrics.largeCorner, placeholderSeed: track.title)
                .frame(width: 260, height: 260)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(track.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(width: 288)
    }
}
