import SwiftUI
import KlangCore

/// Inhalt des Mini-Players (für iOS 26 als Tab-Leisten-Zubehör, für iOS 18 als schwebende Leiste).
struct MiniPlayerContent: View {
    var compact = false
    @Environment(PlaybackController.self) private var player

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            artwork
            VStack(alignment: .leading, spacing: 0) {
                Text(player.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(player.hasContent ? .primary : .secondary)
                    .lineLimit(1)
                if !compact, !player.displaySubtitle.isEmpty {
                    Text(player.displaySubtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.snappy, value: player.displayTitle)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!player.hasContent)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Wiedergeben")

            if !compact {
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!player.hasContent || !player.hasNext)
                .accessibilityLabel("Nächster Titel")
            }
        }
        .padding(.leading, compact ? 6 : 10)
        .padding(.trailing, compact ? 6 : 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(player.hasContent ? "Mini-Player: \(player.displayTitle)" : "Nicht abgespielt")
    }

    @ViewBuilder
    private var artwork: some View {
        let size: CGFloat = compact ? 28 : 40
        Group {
            if let station = player.currentStation, player.isRadio {
                StationArtwork(station: station, cornerRadius: 6)
            } else if player.hasContent {
                ArtworkImage(url: player.artworkURL, pointSize: size, cornerRadius: 6, placeholderSeed: player.displayTitle)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.secondary.opacity(0.2))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.4))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(player.hasContent ? 0.15 : 0), radius: 3, y: 1)
    }
}

#if compiler(>=6.2)
/// iOS 26: Mini-Player als Zubehör der Tab-Leiste (Liquid Glass).
@available(iOS 26.0, *)
struct MiniPlayerAccessory: View {
    let namespace: Namespace.ID
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        MiniPlayerContent(compact: placement == .inline)
            .matchedTransitionSource(id: "miniPlayer", in: namespace)
            .onTapGesture {
                if player.hasContent {
                    router.isPlayerPresented = true
                }
            }
            .accessibilityAction(named: "Player öffnen") {
                router.isPlayerPresented = player.hasContent
            }
    }
}
#endif

/// iOS 18: schwebender Mini-Player über der Tab-Leiste.
struct FloatingMiniPlayer: View {
    let namespace: Namespace.ID
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        MiniPlayerContent()
            .frame(height: KlangMetrics.miniPlayerHeight)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
            }
            .overlay(alignment: .bottom) {
                MiniProgressBar()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .matchedTransitionSource(id: "miniPlayer", in: namespace)
            .onTapGesture {
                if player.hasContent {
                    router.isPlayerPresented = true
                }
            }
            .gesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        if value.translation.height < -24, player.hasContent {
                            router.isPlayerPresented = true
                        }
                    }
            )
    }
}

/// Dünner Fortschrittsbalken (eigene Ansicht, damit nur sie sich zweimal pro Sekunde aktualisiert).
struct MiniProgressBar: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.tint)
                .frame(width: proxy.size.width * player.progress)
                .animation(.linear(duration: 0.5), value: player.progress)
        }
        .frame(height: 2)
        .opacity(player.canSeek ? 1 : 0)
    }
}
