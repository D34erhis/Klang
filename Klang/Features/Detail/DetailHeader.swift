import SwiftUI
import KlangCore

/// Kopfbereich von Album-, Playlist- und Mix-Seiten.
struct DetailHeader<Artwork: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleAction: (() -> Void)? = nil
    var meta: String? = nil
    var notes: String? = nil
    var isPlayDisabled = false
    let play: () -> Void
    let shuffle: () -> Void
    @ViewBuilder let artwork: () -> Artwork

    @State private var showsNotes = false

    var body: some View {
        VStack(spacing: 14) {
            artwork()
                .frame(width: 264, height: 264)
                .shadow(color: .black.opacity(0.22), radius: 18, y: 10)
                .padding(.top, 8)

            VStack(spacing: 3) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if let subtitle, !subtitle.isEmpty {
                    if let subtitleAction {
                        Button(action: subtitleAction) {
                            subtitleText(subtitle)
                        }
                        .buttonStyle(.plain)
                    } else {
                        subtitleText(subtitle)
                    }
                }
                if let meta, !meta.isEmpty {
                    Text(meta)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 24)

            PlayShuffleButtons(isDisabled: isPlayDisabled, play: play, shuffle: shuffle)
                .padding(.horizontal, KlangMetrics.horizontalPadding)

            if let notes, !notes.isEmpty {
                Button {
                    showsNotes = true
                } label: {
                    Text(notes.strippingHTML)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, KlangMetrics.horizontalPadding)
                .sheet(isPresented: $showsNotes) {
                    NotesSheet(title: title, text: notes.strippingHTML)
                }
            }
        }
        .padding(.bottom, 14)
    }
}

/// Vollständiger Beschreibungstext.
struct NotesSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(KlangMetrics.horizontalPadding)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Fußzeile mit Anzahl, Dauer, Quelle und Lizenz.
struct DetailFooter: View {
    var trackCount: Int
    var totalDuration: TimeInterval
    var date: Date? = nil
    var source: MusicSource? = nil
    var license: License? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let date {
                Text(KlangFormat.longDate(date))
            }
            Text("\(KlangFormat.trackCount(trackCount)), \(KlangFormat.longDuration(totalDuration))")
            if let source, source != .local {
                if let license {
                    if let url = license.url {
                        Link(destination: url) {
                            Text("\(source.displayName) · \(license.name)")
                                .underline()
                        }
                    } else {
                        Text("\(source.displayName) · \(license.name)")
                    }
                } else {
                    Text("Quelle: \(source.displayName)")
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, KlangMetrics.horizontalPadding)
        .padding(.vertical, 14)
    }
}

/// Liste nummerierter oder bebilderter Titel mit Trennlinien.
struct TrackListSection: View {
    let tracks: [Track]
    var numbered = false
    var showsArtist = true
    var menuContext: TrackMenuContext = .standard
    let play: (Int) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                VStack(spacing: 0) {
                    TrackRow(
                        track: track,
                        leading: numbered ? .number(track.trackNumber ?? index + 1) : .artwork,
                        showsArtist: showsArtist,
                        menuContext: menuContext
                    ) {
                        play(index)
                    }
                    .padding(.horizontal, KlangMetrics.horizontalPadding)
                    .padding(.vertical, numbered ? 6 : 3)
                    Divider()
                        .padding(.leading, KlangMetrics.horizontalPadding + (numbered ? 38 : 60))
                }
            }
        }
    }
}

/// Symbolleisten-Schaltflächen für Alben/Playlists: Hinzufügen, Laden, Mehr.
struct CollectionToolbarButtons: View {
    let item: MusicItem
    let tracks: [Track]

    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(ToastCenter.self) private var toasts

    private var isSaved: Bool { library.isSaved(item) }

    private var downloadableTracks: [Track] { tracks.filter(downloads.canDownload) }

    private var allDownloaded: Bool {
        !downloadableTracks.isEmpty && downloadableTracks.allSatisfy { library.isDownloaded($0.id) }
    }

    private var isDownloading: Bool {
        tracks.contains { downloads.isDownloading($0.id) }
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                let saved = library.toggleSaved(item, tracks: tracks)
                toasts.show(saved ? "Zur Mediathek hinzugefügt" : "Aus der Mediathek entfernt", symbol: saved ? "plus" : "minus.circle")
            } label: {
                Image(systemName: isSaved ? "checkmark" : "plus")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(isSaved ? "Aus der Mediathek entfernen" : "Zur Mediathek hinzufügen")

            if !downloadableTracks.isEmpty {
                Button {
                    if allDownloaded {
                        for track in downloadableTracks {
                            library.removeDownload(track.id)
                        }
                        toasts.show("Downloads entfernt", symbol: "trash")
                    } else {
                        if !isSaved, case .album = item {
                            library.toggleSaved(item, tracks: tracks)
                        }
                        downloads.download(downloadableTracks)
                    }
                } label: {
                    if isDownloading {
                        ProgressView()
                    } else {
                        Image(systemName: allDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle")
                    }
                }
                .accessibilityLabel(allDownloaded ? "Downloads entfernen" : "Laden")
            }

            Menu {
                ItemMenuItems(item: item)
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Weitere Optionen")
        }
    }
}

extension DetailHeader {
    fileprivate func subtitleText(_ text: String) -> some View {
        Text(text)
            .font(.title3)
            .foregroundStyle(.tint)
            .multilineTextAlignment(.center)
            .lineLimit(2)
    }
}
