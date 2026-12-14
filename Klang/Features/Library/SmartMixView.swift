import SwiftUI
import KlangCore

/// Automatische Playlist (Lieblingsmix, Entdeckungsmix, Chill-Mix, Wiederentdeckt, Meistgespielt, Neu hinzugefügt).
struct SmartMixView: View {
    let mix: SmartMix

    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(ToastCenter.self) private var toasts
    @Environment(AppRouter.self) private var router
    @Environment(NetworkMonitor.self) private var network

    @State private var state: LoadState<[Track]> = .idle
    @State private var updatedAt: Date?

    private var origin: PlaybackOrigin { .smartMix(mix) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                let tracks = state.value ?? []
                DetailHeader(
                    title: mix.title,
                    subtitle: "Klang Mix",
                    meta: updatedAt.map { "Aktualisiert: \(KlangFormat.longDate($0))" },
                    isPlayDisabled: tracks.isEmpty,
                    play: { player.play(tracks, shuffle: false, origin: origin, title: mix.title) },
                    shuffle: { player.play(tracks, shuffle: true, origin: origin, title: mix.title) }
                ) {
                    MixArtwork(title: mix.title, gradient: KlangGradients.mix(mix), symbol: mix.symbolName, cornerRadius: KlangMetrics.largeCorner)
                }

                Text(mix.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 12)

                switch state {
                case .idle, .loading:
                    LoadingView(text: "Mix wird zusammengestellt …")
                case .failed(let message):
                    ErrorStateView(message: message) {
                        await load()
                    }
                case .loaded(let tracks):
                    if tracks.isEmpty {
                        ContentUnavailableView("Noch nichts zu mischen", systemImage: mix.symbolName, description: Text(emptyHint))
                    } else {
                        Divider()
                            .padding(.leading, KlangMetrics.horizontalPadding)
                        TrackListSection(tracks: tracks) { index in
                            player.play(tracks, startingAt: index, origin: origin, title: mix.title)
                        }
                        DetailFooter(trackCount: tracks.count, totalDuration: tracks.compactMap(\.duration).reduce(0, +))
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle(mix.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await load() }
                    } label: {
                        Label("Neu zusammenstellen", systemImage: "arrow.triangle.2.circlepath")
                    }
                    if let tracks = state.value, !tracks.isEmpty {
                        Button {
                            let name = "\(mix.title) – \(Date().formatted(date: .abbreviated, time: .omitted))"
                            let playlist = library.createPlaylist(name: name, details: mix.subtitle, tracks: tracks)
                            toasts.show("Als Playlist „\(playlist.name)“ gesichert", symbol: "checkmark")
                        } label: {
                            Label("Als Playlist sichern", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            player.playLater(tracks)
                            toasts.show("Wird später gespielt", symbol: "text.line.last.and.arrowtriangle.forward")
                        } label: {
                            Label("Später spielen", systemImage: "text.line.last.and.arrowtriangle.forward")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Weitere Optionen")
            }
        }
        .task {
            if state.value == nil {
                await load()
            }
        }
    }

    private var emptyHint: String {
        switch mix {
        case .favoritesMix:
            return "Markiere Titel mit dem Stern oder füge Songs zur Mediathek hinzu – daraus entsteht jede Woche dein Lieblingsmix."
        case .rediscover:
            return "Hier erscheinen Titel, die du vor mehr als einem Monat oft gehört hast."
        case .mostPlayed:
            return "Sobald du Musik hörst, zeigt dieser Mix deine meistgespielten Titel."
        case .recentlyAdded:
            return "Füge Songs zu deiner Mediathek hinzu."
        case .discoveryMix, .chillMix:
            return network.isOnline
                ? "Gerade wurden keine passenden Titel gefunden. Versuche es später erneut."
                : "Für diesen Mix wird eine Internetverbindung benötigt."
        }
    }

    private func load() async {
        if state.value == nil {
            state = .loading
        }
        let tracks = await library.smartMixTracks(mix, catalog: .shared)
        guard !Task.isCancelled else {
            if state.value == nil { state = .idle }
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            state = .loaded(tracks)
        }
        updatedAt = Date()
    }
}
