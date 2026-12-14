import SwiftUI
import KlangCore

/// Titelinformationen inkl. Quelle und Lizenz (Transparenz über die Herkunft der Musik).
struct TrackInfoSheet: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtworkImage(url: track.artwork?.url(forPointSize: 72), pointSize: 72, cornerRadius: 6, placeholderSeed: track.title)
                            .frame(width: 72, height: 72)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.headline)
                            Text(track.artistName)
                                .foregroundStyle(.secondary)
                            if let album = track.albumTitle, !album.isEmpty {
                                Text(album)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Details") {
                    if let genre = track.genre, !genre.isEmpty {
                        InfoRow(title: "Genre", value: genre)
                    }
                    if let mood = track.mood, !mood.isEmpty {
                        InfoRow(title: "Stimmung", value: mood)
                    }
                    if let date = track.releaseDate {
                        InfoRow(title: "Veröffentlicht", value: KlangFormat.longDate(date))
                    }
                    if let duration = track.duration {
                        InfoRow(title: "Dauer", value: KlangFormat.duration(duration))
                    }
                    if let number = track.trackNumber {
                        InfoRow(title: "Titelnummer", value: "\(number)")
                    }
                    if let plays = track.playCount, plays > 0 {
                        InfoRow(title: "Wiedergaben bei \(track.source.displayName)", value: KlangFormat.grouped(plays))
                    }
                    if let favorites = track.favoriteCount, favorites > 0 {
                        InfoRow(title: "Favorisiert", value: KlangFormat.grouped(favorites))
                    }
                    if let record = library.record(for: track.id), record.playCount > 0 {
                        InfoRow(title: "Von dir gespielt", value: "\(record.playCount)×")
                    }
                    ForEach(track.extraInfo.sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                        InfoRow(title: entry.key, value: entry.value)
                    }
                }

                Section {
                    InfoRow(title: "Quelle", value: track.source.displayName)
                    if let license = track.license {
                        if let url = license.url {
                            Link(destination: url) {
                                LabeledContent("Lizenz") {
                                    HStack(spacing: 4) {
                                        Text(license.name)
                                        Image(systemName: "arrow.up.right.square")
                                    }
                                }
                            }
                        } else {
                            InfoRow(title: "Lizenz", value: license.name)
                        }
                    }
                    InfoRow(title: "Offline-Nutzung", value: offlineText)
                    if let permalink = track.permalink {
                        Link(destination: permalink) {
                            Label("Bei \(track.source.displayName) öffnen", systemImage: "safari")
                        }
                    }
                } header: {
                    Text("Quelle & Lizenz")
                } footer: {
                    Text(track.source.licenseSummary)
                }

                if let record = library.record(for: track.id), let downloadedAt = record.downloadedAt {
                    Section("Offline verfügbar") {
                        InfoRow(title: "Geladen am", value: KlangFormat.longDate(downloadedAt))
                        InfoRow(title: "Größe", value: KlangFormat.fileSize(record.downloadSize))
                    }
                }
            }
            .navigationTitle("Titelinfos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var offlineText: String {
        if track.isLocal { return "Eigene Datei" }
        if library.isDownloaded(track.id) { return "Geladen" }
        return track.isDownloadable ? "Download erlaubt" : "Nur Streaming"
    }
}

struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        LabeledContent(title) {
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
