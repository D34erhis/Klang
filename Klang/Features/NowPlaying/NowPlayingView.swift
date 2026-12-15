import SwiftUI
import KlangCore

/// Vollbild-Player: großes Cover, Titel, Fortschritt, Steuerung, Lautstärke,
/// Songtexte, Warteschlange und AirPlay – mit Farben aus dem Cover.
struct NowPlayingView: View {
    enum Panel {
        case artwork
        case lyrics
        case queue
    }

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(AudioRouteMonitor.self) private var route
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var panel: Panel = .artwork
    @State private var volume = SystemVolume()
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        @Bindable var router = router
        ZStack {
            PlayerBackground(palette: player.palette, animated: settings.animatedBackground && !reduceMotion)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                grabber
                Group {
                    switch panel {
                    case .artwork:
                        artworkPanel
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    case .lyrics:
                        VStack(spacing: 14) {
                            compactHeader
                            LyricsPanel(track: player.currentTrack)
                        }
                        .transition(.opacity)
                    case .queue:
                        VStack(spacing: 14) {
                            compactHeader
                            QueuePanel()
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxHeight: .infinity)

                controls
            }
            .padding(.horizontal, 26)
        }
        .offset(y: dragOffset)
        .environment(\.colorScheme, .dark)
        .background {
            HiddenVolumeView(volume: volume)
                .frame(width: 2, height: 2)
                .allowsHitTesting(false)
        }
        .overlay {
            ToastOverlay()
        }
        .sheet(item: $router.playerSheet) { sheet in
            SheetContent(sheet: sheet)
        }
        .onChange(of: player.hasContent) { _, hasContent in
            if !hasContent { dismiss() }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: panel)
    }

    // MARK: - Griff zum Schließen

    private var grabber: some View {
        Capsule()
            .fill(.white.opacity(0.4))
            .frame(width: 38, height: 5)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .onChanged { value in
                        dragOffset = max(value.translation.height, 0)
                    }
                    .onEnded { value in
                        if value.translation.height > 120 || value.predictedEndTranslation.height > 300 {
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .onTapGesture { dismiss() }
            .accessibilityLabel("Player schließen")
            .accessibilityAddTraits(.isButton)
    }

    // MARK: - Großes Cover

    private var artworkPanel: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)
            largeArtwork
            Spacer(minLength: 24)
            titleRow
                .padding(.bottom, 14)
        }
    }

    private var largeArtwork: some View {
        Group {
            if player.isRadio, let station = player.currentStation {
                StationArtwork(station: station, cornerRadius: KlangMetrics.largeCorner)
            } else {
                ArtworkImage(
                    url: player.artworkURL,
                    pointSize: 360,
                    cornerRadius: KlangMetrics.largeCorner,
                    placeholderSeed: player.currentTrack?.albumTitle ?? player.displayTitle
                )
            }
        }
        .shadow(color: .black.opacity(player.isPlaying ? 0.4 : 0.2), radius: player.isPlaying ? 28 : 12, y: player.isPlaying ? 16 : 6)
        .scaleEffect(player.isPlaying || reduceMotion ? 1 : 0.84)
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: player.isPlaying)
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    if value.translation.width < -60 {
                        player.next()
                    } else if value.translation.width > 60 {
                        player.previous()
                    }
                }
        )
        .accessibilityLabel("Cover von \(player.displayTitle)")
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.displayTitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if player.isRadio {
                    Text(player.displaySubtitle)
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                } else {
                    Button {
                        openArtist()
                    } label: {
                        Text(player.displaySubtitle)
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            favoriteButton
            moreMenu
        }
    }

    /// Kopfzeile in den Ansichten „Songtext“ und „Warteschlange“.
    private var compactHeader: some View {
        HStack(spacing: 12) {
            Group {
                if player.isRadio, let station = player.currentStation {
                    StationArtwork(station: station, cornerRadius: 6)
                } else {
                    ArtworkImage(url: player.artworkURL, pointSize: 64, cornerRadius: 6, placeholderSeed: player.displayTitle)
                }
            }
            .frame(width: 64, height: 64)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            .onTapGesture { panel = .artwork }

            VStack(alignment: .leading, spacing: 2) {
                Text(player.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.displaySubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            favoriteButton
            moreMenu
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var favoriteButton: some View {
        if let track = player.currentTrack, !player.isRadio {
            let isFavorite = library.isFavorite(track.id)
            Button {
                library.toggleFavorite(track)
            } label: {
                PlayerCircleButtonLabel(symbol: isFavorite ? "star.fill" : "star", isActive: isFavorite)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: isFavorite)
            .accessibilityLabel(isFavorite ? "Nicht mehr favorisieren" : "Favorisieren")
        } else if let station = player.currentStation, player.isRadio {
            let isFavorite = library.isFavoriteStation(station.id)
            Button {
                library.toggleFavoriteStation(station)
            } label: {
                PlayerCircleButtonLabel(symbol: isFavorite ? "star.fill" : "star", isActive: isFavorite)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: isFavorite)
            .accessibilityLabel(isFavorite ? "Aus Lieblingssendern entfernen" : "Zu Lieblingssendern")
        }
    }

    private var moreMenu: some View {
        Menu {
            if let track = player.currentTrack, !player.isRadio {
                TrackMenuItems(track: track, context: .nowPlaying)
            } else if let station = player.currentStation {
                StationMenuItems(station: station)
            }
            Section {
                sleepTimerMenu
            }
        } label: {
            PlayerCircleButtonLabel(symbol: "ellipsis")
        }
        .accessibilityLabel("Weitere Optionen")
    }

    private var sleepTimerMenu: some View {
        Menu {
            if player.sleepTimerEnd != nil || player.stopAfterCurrentTrack {
                Button("Schlaf-Timer ausschalten", role: .destructive) {
                    player.setSleepTimer(minutes: nil)
                }
            }
            ForEach([5, 15, 30, 45, 60, 90], id: \.self) { minutes in
                Button("\(minutes) Minuten") {
                    player.setSleepTimer(minutes: minutes)
                }
            }
            if !player.isRadio {
                Button("Am Ende des Titels") {
                    player.setSleepAtEndOfTrack()
                }
            }
        } label: {
            if let end = player.sleepTimerEnd {
                Label("Schlaf-Timer bis \(end.formatted(date: .omitted, time: .shortened))", systemImage: "moon.zzz.fill")
            } else if player.stopAfterCurrentTrack {
                Label("Schlaf-Timer: Ende des Titels", systemImage: "moon.zzz.fill")
            } else {
                Label("Schlaf-Timer", systemImage: "moon.zzz")
            }
        }
    }

    // MARK: - Steuerung

    private var controls: some View {
        VStack(spacing: 18) {
            if player.isRadio {
                LiveIndicator()
            } else {
                PlaybackScrubber()
            }
            TransportControls()
                .padding(.vertical, 6)
            VStack(spacing: 6) {
                VolumeControl(volume: volume)
                if route.current.isExternal {
                    OutputDeviceCaption(device: route.current)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(.snappy, value: route.current)
            bottomBar
        }
        .padding(.bottom, 6)
    }

    private var bottomBar: some View {
        HStack {
            Spacer()
            PanelToggleButton(symbol: panel == .lyrics ? "quote.bubble.fill" : "quote.bubble", isOn: panel == .lyrics, label: "Songtext") {
                panel = panel == .lyrics ? .artwork : .lyrics
            }
            Spacer()
            OutputRouteButton()
            Spacer()
            PanelToggleButton(symbol: "list.bullet", isOn: panel == .queue, label: "Warteschlange") {
                panel = panel == .queue ? .artwork : .queue
            }
            Spacer()
        }
        .foregroundStyle(.white.opacity(0.75))
    }

    private func openArtist() {
        guard let track = player.currentTrack else { return }
        if track.isLocal {
            router.open(.localArtist(name: track.artistName))
        } else if let artistID = track.artistID, MusicCatalog.shared.canOpen(id: artistID) {
            router.open(.artistID(id: artistID, name: track.artistName))
        } else {
            router.search(track.artistName)
        }
    }
}

/// Schaltflächen „Songtext“ und „Warteschlange“.
struct PanelToggleButton: View {
    let symbol: String
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(isOn ? Color.black.opacity(0.75) : Color.white.opacity(0.75))
                .frame(width: 44, height: 44)
                .background(Circle().fill(.white.opacity(isOn ? 0.85 : 0)))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
