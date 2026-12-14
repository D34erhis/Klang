import SwiftUI
import KlangCore

/// Zeile für einen Radiosender (Listen in Radio, Suche und Mediathek).
struct StationRow: View {
    let station: RadioStation
    var context: [RadioStation] = []

    @Environment(PlaybackController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(ToastCenter.self) private var toasts

    private var isFavorite: Bool { library.isFavoriteStation(station.id) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.playRadio(station, context: context)
            } label: {
                HStack(spacing: 12) {
                    StationArtwork(station: station, cornerRadius: KlangMetrics.smallCorner + 2)
                        .frame(width: 52, height: 52)
                        .overlay {
                            if player.isCurrent(station) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: KlangMetrics.smallCorner + 2, style: .continuous)
                                        .fill(.black.opacity(0.45))
                                    NowPlayingIndicator(isAnimating: player.isPlaying, style: AnyShapeStyle(.white))
                                }
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.name)
                            .font(.body)
                            .foregroundStyle(player.isCurrent(station) ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                let added = library.toggleFavoriteStation(station)
                toasts.show(added ? "Zu Lieblingssendern hinzugefügt" : "Aus Lieblingssendern entfernt", symbol: added ? "star.fill" : "star.slash")
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.body)
                    .foregroundStyle(isFavorite ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "Aus Lieblingssendern entfernen" : "Zu Lieblingssendern")
        }
        .contextMenu {
            StationMenuItems(station: station)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        let base = station.subtitle
        if !base.isEmpty { parts.append(base) }
        if let quality = station.qualityText { parts.append(quality) }
        return parts.isEmpty ? "Radiosender" : parts.joined(separator: " · ")
    }
}
