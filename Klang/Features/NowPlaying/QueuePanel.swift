import SwiftUI
import KlangCore

/// Warteschlange im Player: Verlauf, aktueller Titel, „Als Nächstes“, Kontext und Autoplay.
struct QueuePanel: View {
    @Environment(PlaybackController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(spacing: 10) {
            header
            if player.isRadio {
                radioQueue
            } else {
                queueList
            }
        }
    }

    // MARK: - Kopf mit Zufall / Wiederholen / Autoplay / Übergänge

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(player.isRadio ? "Radiosender" : "Als Nächstes")
                    .font(.headline)
                    .foregroundStyle(.white)
                if let title = player.queue.contextTitle, !player.isRadio {
                    Text("Aus: \(title)")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if !player.isRadio {
                QueueToggle(symbol: "shuffle", isOn: player.isShuffled, label: "Zufällige Wiedergabe") {
                    player.toggleShuffle()
                }
                QueueToggle(
                    symbol: player.repeatMode == .one ? "repeat.1" : "repeat",
                    isOn: player.repeatMode != .off,
                    label: "Wiederholen: \(player.repeatMode.displayName)"
                ) {
                    player.cycleRepeatMode()
                }
                QueueToggle(symbol: "infinity", isOn: settings.autoplay, label: "Autoplay") {
                    settings.autoplay.toggle()
                }
                QueueToggle(
                    symbol: "arrow.triangle.merge",
                    isOn: settings.transitionMode != .off,
                    label: "Übergänge: \(settings.transitionMode.displayName)"
                ) {
                    settings.toggleTransitions()
                    player.transitionSettingsChanged()
                }
            }
        }
    }

    // MARK: - Titel-Warteschlange

    private var queueList: some View {
        ScrollViewReader { proxy in
            List {
                let history = Array(player.queue.history.suffix(25))
                if !history.isEmpty {
                    Section {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, entry in
                            QueueRow(track: entry.track, isDimmed: true)
                                .onTapGesture { player.replay(entry) }
                        }
                    } header: {
                        HStack {
                            QueueSectionTitle(text: "Verlauf")
                            Spacer()
                            Button("Löschen") { player.clearHistory() }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }

                if let current = player.queue.current {
                    Section {
                        QueueRow(track: current.track, isCurrent: true)
                            .id("current")
                    } header: {
                        QueueSectionTitle(text: "Wird gespielt")
                    }
                }

                if !player.queue.userQueue.isEmpty {
                    Section {
                        ForEach(Array(player.queue.userQueue.enumerated()), id: \.element.id) { index, entry in
                            QueueRow(track: entry.track)
                                .onTapGesture { player.jumpToUserQueue(index: index) }
                        }
                        .onMove { player.moveInUserQueue(from: $0, to: $1) }
                        .onDelete { player.removeFromUserQueue(at: $0) }
                    } header: {
                        HStack {
                            QueueSectionTitle(text: "Als Nächstes in der Warteschlange")
                            Spacer()
                            Button("Leeren") { player.clearUserQueue() }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }

                let upcoming = player.queue.upcomingContext
                if !upcoming.isEmpty {
                    Section {
                        ForEach(Array(upcoming.enumerated()), id: \.element.id) { offset, entry in
                            QueueRow(track: entry.track, isAutoplay: player.autoplayEntryIDs.contains(entry.id))
                                .onTapGesture { player.jumpToUpcoming(offset: offset) }
                        }
                        .onMove { player.moveUpcoming(from: $0, to: $1) }
                        .onDelete { player.removeUpcoming(at: $0) }
                    } header: {
                        HStack {
                            QueueSectionTitle(text: contextHeader(upcoming))
                            Spacer()
                            Button("Leeren") { player.clearUpcoming() }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }

                if player.isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView().tint(.white)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if upcoming.isEmpty && player.queue.userQueue.isEmpty {
                    Text(settings.autoplay
                         ? "Am Ende spielt Music automatisch ähnliche Musik weiter."
                         : "Die Warteschlange ist leer. Mit „Als Nächstes spielen“ fügst du Titel hinzu.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.55))
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 56)
            .onAppear {
                proxy.scrollTo("current", anchor: .top)
            }
        }
    }

    private func contextHeader(_ upcoming: [QueueEntry]) -> String {
        if upcoming.allSatisfy({ player.autoplayEntryIDs.contains($0.id) }) {
            return "Automatische Wiedergabe"
        }
        if let seed = player.stationSeed {
            return seed.title
        }
        if let title = player.queue.contextTitle {
            return "Weiter aus „\(title)“"
        }
        return "Weiter"
    }

    // MARK: - Radio

    private var radioQueue: some View {
        List {
            ForEach(player.radioContext) { station in
                HStack(spacing: 12) {
                    StationArtwork(station: station, cornerRadius: 6)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.name)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(station.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    Spacer()
                    if player.isCurrent(station) {
                        NowPlayingIndicator(isAnimating: player.isPlaying, style: AnyShapeStyle(.white))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    player.playRadio(station, context: player.radioContext)
                }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(.white.opacity(0.15))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

private struct QueueSectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.75))
            .textCase(nil)
    }
}

/// Zeile in der Warteschlange.
struct QueueRow: View {
    let track: Track
    var isCurrent = false
    var isDimmed = false
    var isAutoplay = false

    @Environment(PlaybackController.self) private var player

    var body: some View {
        HStack(spacing: 12) {
            ArtworkImage(url: track.artwork?.url(forPointSize: 44), pointSize: 44, cornerRadius: 5, placeholderSeed: track.albumTitle ?? track.title)
                .frame(width: 44, height: 44)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.4))
                        NowPlayingIndicator(isAnimating: player.isPlaying, style: AnyShapeStyle(.white))
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(track.artistName)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isAutoplay {
                Image(systemName: "infinity")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            if !isCurrent && !isDimmed {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.white.opacity(0.4))
                    .accessibilityHidden(true)
            }
        }
        .opacity(isDimmed ? 0.6 : 1)
        .contentShape(Rectangle())
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(.white.opacity(0.15))
        .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
        .contextMenu {
            TrackMenuItems(track: track, context: .nowPlaying)
        }
    }
}

/// Umschalter (Zufall, Wiederholen, Autoplay, Übergänge) als Kapsel.
struct QueueToggle: View {
    let symbol: String
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn ? Color.black.opacity(0.8) : Color.white)
                .frame(width: 44, height: 30)
                .background(Capsule().fill(.white.opacity(isOn ? 0.9 : 0.16)))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .animation(.snappy(duration: 0.2), value: isOn)
    }
}
