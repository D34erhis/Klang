import SwiftUI
import UniformTypeIdentifiers
import KlangCore

/// Songtexte im Player: synchronisiert (Zeile für Zeile mitlaufend) oder als Text.
struct LyricsPanel: View {
    let track: Track?

    @Environment(ToastCenter.self) private var toasts
    @Environment(AppleMusicService.self) private var appleMusic
    @State private var lyrics: Lyrics?
    @State private var isLoaded = false
    @State private var showImporter = false
    @State private var hasImported = false

    var body: some View {
        Group {
            if let track {
                if let lyrics {
                    VStack(spacing: 0) {
                        switch lyrics {
                        case .synced(let lines):
                            SyncedLyricsView(lines: lines)
                        case .plain(let lines):
                            PlainLyricsView(lines: lines)
                        }
                        if hasImported {
                            Button("Eigenen Songtext entfernen", role: .destructive) {
                                LyricsService.removeImportedLyrics(for: track)
                                Task { await load(track) }
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.bottom, 6)
                        }
                    }
                } else if isLoaded {
                    noLyrics
                } else {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView(
                    "Keine Songtexte",
                    systemImage: "quote.bubble",
                    description: Text("Für Live-Radio sind keine Songtexte verfügbar.")
                )
                .foregroundStyle(.white)
            }
        }
        .task(id: track?.id) {
            if let track {
                await load(track)
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.lyricTypes) { result in
            guard let track, case .success(let url) = result else { return }
            do {
                lyrics = try LyricsService.importLyrics(from: url, for: track)
                hasImported = true
                toasts.show("Songtext hinzugefügt", symbol: "quote.bubble.fill")
            } catch {
                toasts.showError(KlangError(error).localizedDescription)
            }
        }
    }

    static var lyricTypes: [UTType] {
        var types: [UTType] = [.plainText, .text]
        if let lrc = UTType(filenameExtension: "lrc") {
            types.insert(lrc, at: 0)
        }
        return types
    }

    private func load(_ track: Track) async {
        isLoaded = false
        let result = await Task.detached(priority: .userInitiated) {
            (LyricsService.lyrics(for: track), LyricsService.hasImportedLyrics(for: track))
        }.value
        lyrics = result.0
        hasImported = result.1
        isLoaded = true
    }

    private var noLyrics: some View {
        ContentUnavailableView {
            Label("Kein Songtext verfügbar", systemImage: "quote.bubble")
        } description: {
            if track?.isAppleMusic == true {
                Text("Songtexte zu Titeln aus Apple Music zeigt die Musik-App von Apple. Du kannst auch eine eigene LRC- oder Textdatei hinzufügen.")
            } else {
                Text("Music zeigt nur Songtexte, die die Musikquelle lizenziert mitliefert oder die du selbst hinzufügst (LRC- oder Textdatei).")
            }
        } actions: {
            if track?.isAppleMusic == true {
                Button {
                    appleMusic.openMusicApp()
                } label: {
                    Label("In der Musik-App ansehen", systemImage: "arrow.up.forward.app")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            Button {
                showImporter = true
            } label: {
                Label("Songtext-Datei hinzufügen", systemImage: "doc.badge.plus")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .foregroundStyle(.white)
    }
}

/// Synchronisierte Songtexte: aktuelle Zeile hervorgehoben, automatisches Mitscrollen, Tippen springt.
struct SyncedLyricsView: View {
    let lines: [LyricLine]

    @Environment(PlaybackController.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activeIndex: Int?
    @State private var lastUserScroll = Date.distantPast

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Button {
                            player.seek(to: line.time)
                            if !player.isPlaying {
                                player.play()
                            }
                        } label: {
                            Text(line.isInstrumental ? "♪ ♪ ♪" : line.text)
                                .font(.system(size: 28, weight: .bold))
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(.white.opacity(index == activeIndex ? 1 : 0.32))
                                .scaleEffect(index == activeIndex ? 1 : 0.96, anchor: .leading)
                                .blur(radius: blur(for: index))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(index)
                    }
                }
                .padding(.vertical, 140)
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    lastUserScroll = Date()
                }
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.08),
                        .init(color: .black, location: 0.86),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .task(id: lines.count) {
                while !Task.isCancelled {
                    let index = LyricsParser.activeLineIndex(in: lines, at: player.exactCurrentTime + 0.3)
                    if index != activeIndex {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85)) {
                            activeIndex = index
                        }
                        if let index, Date().timeIntervalSince(lastUserScroll) > 3 {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) {
                                proxy.scrollTo(index, anchor: UnitPoint(x: 0, y: 0.32))
                            }
                        }
                    }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
        }
    }

    private func blur(for index: Int) -> CGFloat {
        guard let activeIndex, !reduceMotion else { return 0 }
        let distance = abs(index - activeIndex)
        return distance <= 1 ? 0 : min(CGFloat(distance - 1) * 0.6, 2)
    }
}

/// Klartext-Songtexte (ohne Zeitstempel).
struct PlainLyricsView: View {
    let lines: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Nicht synchronisiert")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.5))
                    .textCase(.uppercase)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 24)
            .textSelection(.enabled)
        }
        .scrollIndicators(.hidden)
    }
}
