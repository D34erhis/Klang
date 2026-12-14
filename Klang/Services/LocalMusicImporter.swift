import AVFoundation
import CryptoKit
import Foundation
import UniformTypeIdentifiers
import KlangCore

/// Importiert eigene Audiodateien (Dateien-App, AirDrop, „Öffnen in …“, Finder-Dateifreigabe).
///
/// Dateien werden in den Ordner „Klang Musik“ kopiert, Metadaten (Titel, Interpret, Album,
/// Cover, eingebettete Songtexte) werden ausgelesen. Liegt neben einer Datei eine gleichnamige
/// `.lrc`-Datei, wird sie als synchronisierter Songtext übernommen.
@MainActor
@Observable
final class LocalMusicImporter {
    private(set) var isImporting = false
    private(set) var statusText: String?

    private let library: LibraryStore
    private let toasts: ToastCenter

    static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "aifc", "caf", "flac", "mp4", "alac"]

    /// Dateitypen für den Dateiauswahl-Dialog.
    static var importTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        if let flac = UTType(filenameExtension: "flac") { types.append(flac) }
        if let lrc = UTType(filenameExtension: "lrc") { types.append(lrc) }
        types.append(.plainText)
        return types
    }

    init(library: LibraryStore, toasts: ToastCenter) {
        self.library = library
        self.toasts = toasts
    }

    // MARK: - Import ausgewählter Dateien

    func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        defer {
            isImporting = false
            statusText = nil
        }

        let audioFiles = urls.filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) }
        let lyricFiles = urls.filter { ["lrc", "txt"].contains($0.pathExtension.lowercased()) }

        guard !audioFiles.isEmpty else {
            toasts.showError(lyricFiles.isEmpty
                ? "Dieses Dateiformat wird nicht unterstützt."
                : "Songtexte kannst du im Player unter „Songtext“ einem Titel zuordnen.")
            return
        }

        var imported: [Track] = []
        var failed = 0
        for (index, url) in audioFiles.enumerated() {
            statusText = "Importiere \(index + 1) von \(audioFiles.count) …"
            guard let fileName = copyIntoLibrary(url) else {
                failed += 1
                continue
            }
            let destination = FileLocations.importedMusic.appendingPathComponent(fileName)
            let baseName = url.deletingPathExtension().lastPathComponent.lowercased()
            if let lyricFile = lyricFiles.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == baseName }) {
                copySidecar(lyricFile, besides: destination)
            }
            if let track = await Self.makeTrack(fileURL: destination, fileName: fileName) {
                imported.append(track)
            } else {
                try? FileManager.default.removeItem(at: destination)
                failed += 1
            }
        }
        finish(imported: imported, failed: failed)
    }

    /// Sucht im Ordner „Klang Musik“ (und im Dokumente-Ordner) nach neuen Dateien,
    /// z. B. nach dem Kopieren über die Dateien-App oder den Finder.
    func scanForNewFiles() async {
        guard !isImporting else { return }
        isImporting = true
        defer {
            isImporting = false
            statusText = nil
        }
        statusText = "Suche nach neuen Dateien …"

        let fileManager = FileManager.default
        // Dateien im Dokumente-Hauptordner in den Musikordner verschieben.
        if let rootFiles = try? fileManager.contentsOfDirectory(at: FileLocations.documents, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for file in rootFiles where Self.audioExtensions.contains(file.pathExtension.lowercased()) || file.pathExtension.lowercased() == "lrc" {
                let name = FileLocations.uniqueFileName(for: file.lastPathComponent, in: FileLocations.importedMusic)
                try? fileManager.moveItem(at: file, to: FileLocations.importedMusic.appendingPathComponent(name))
            }
        }

        let known = library.knownLocalFileNames()
        var imported: [Track] = []
        var failed = 0
        let files = (try? fileManager.contentsOfDirectory(at: FileLocations.importedMusic, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let newFiles = files.filter { Self.audioExtensions.contains($0.pathExtension.lowercased()) && !known.contains($0.lastPathComponent) }
        for (index, file) in newFiles.enumerated() {
            statusText = "Importiere \(index + 1) von \(newFiles.count) …"
            if let track = await Self.makeTrack(fileURL: file, fileName: file.lastPathComponent) {
                imported.append(track)
            } else {
                failed += 1
            }
        }
        if imported.isEmpty && failed == 0 {
            toasts.show("Keine neuen Dateien gefunden", symbol: "folder")
            return
        }
        finish(imported: imported, failed: failed)
    }

    /// „Öffnen in Klang“ aus anderen Apps.
    func handleOpenURL(_ url: URL) async {
        guard url.isFileURL else { return }
        await importFiles([url])
    }

    private func finish(imported: [Track], failed: Int) {
        library.addLocalTracks(imported)
        if imported.isEmpty {
            toasts.showError("Die Dateien konnten nicht importiert werden.")
        } else if failed > 0 {
            toasts.show("\(imported.count) importiert, \(failed) nicht lesbar", symbol: "square.and.arrow.down")
        } else {
            toasts.show(imported.count == 1 ? "1 Titel importiert" : "\(imported.count) Titel importiert", symbol: "square.and.arrow.down.fill")
        }
    }

    private func copyIntoLibrary(_ url: URL) -> String? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let fileManager = FileManager.default
        // Bereits im Musikordner? Dann nicht kopieren.
        if url.deletingLastPathComponent().standardizedFileURL.path == FileLocations.importedMusic.standardizedFileURL.path {
            return url.lastPathComponent
        }
        let fileName = FileLocations.uniqueFileName(for: url.lastPathComponent, in: FileLocations.importedMusic)
        let destination = FileLocations.importedMusic.appendingPathComponent(fileName)
        do {
            try fileManager.copyItem(at: url, to: destination)
            return fileName
        } catch {
            return nil
        }
    }

    private func copySidecar(_ url: URL, besides audioFile: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let destination = audioFile.deletingPathExtension().appendingPathExtension("lrc")
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: url, to: destination)
    }

    // MARK: - Metadaten

    /// Liest die Metadaten einer Audiodatei und erzeugt einen Titel.
    nonisolated static func makeTrack(fileURL: URL, fileName: String) async -> Track? {
        let asset = AVURLAsset(url: fileURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let isPlayable = try? await asset.load(.isPlayable), isPlayable else { return nil }

        let durationTime = try? await asset.load(.duration)
        let duration = durationTime.map(\.seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let common = (try? await asset.load(.commonMetadata)) ?? []
        let all = (try? await asset.load(.metadata)) ?? []

        func cleaned(_ value: String?) -> String? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }

        func commonString(_ key: AVMetadataKey) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: common, withKey: key, keySpace: .common).first else { return nil }
            guard let value = try? await item.load(.stringValue) else { return nil }
            return cleaned(value)
        }

        func identifiedString(_ identifiers: [AVMetadataIdentifier]) async -> String? {
            for identifier in identifiers {
                guard let item = AVMetadataItem.metadataItems(from: all, filteredByIdentifier: identifier).first else { continue }
                guard let value = try? await item.load(.stringValue) else { continue }
                if let text = cleaned(value) {
                    return text
                }
            }
            return nil
        }

        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent.cleanedFileTitle
        let title = await commonString(.commonKeyTitle) ?? fallbackTitle
        var artist = await commonString(.commonKeyArtist)
        if artist == nil {
            artist = await identifiedString([.id3MetadataLeadPerformer, .iTunesMetadataAlbumArtist])
        }
        let album = await commonString(.commonKeyAlbumName)
        let genre = await identifiedString([.id3MetadataContentType, .iTunesMetadataUserGenre, .quickTimeMetadataGenre])
        var yearText = await identifiedString([.id3MetadataYear, .id3MetadataRecordingTime, .iTunesMetadataReleaseDate])
        if yearText == nil {
            yearText = await commonString(.commonKeyCreationDate)
        }
        let trackText = await identifiedString([.id3MetadataTrackNumber])
        let lyrics = await identifiedString([.id3MetadataUnsynchronizedLyric, .iTunesMetadataLyrics])

        var artwork: Artwork?
        if let item = AVMetadataItem.metadataItems(from: common, withKey: AVMetadataKey.commonKeyArtwork, keySpace: .common).first,
           let data = try? await item.load(.dataValue), !data.isEmpty {
            let artworkName = artworkFileName(for: fileName)
            let destination = FileLocations.artwork.appendingPathComponent(artworkName)
            if (try? data.write(to: destination, options: .atomic)) != nil {
                artwork = Artwork(single: FileLocations.localArtworkURL(fileName: artworkName))
            }
        }

        let trackNumber = trackText.flatMap { Int($0.split(separator: "/").first.map(String.init) ?? $0) }
        let releaseDate = yearText.flatMap { DateParser.parse(String($0.prefix(10))) }

        return Track(
            source: .local,
            sourceID: fileName,
            title: title,
            artistName: artist ?? "Unbekannte:r Künstler:in",
            albumTitle: album,
            duration: duration,
            artwork: artwork,
            streamURL: nil,
            genre: genre,
            releaseDate: releaseDate,
            trackNumber: trackNumber,
            lyrics: lyrics,
            isDownloadable: false,
            localFileName: fileName,
            extraInfo: ["Datei": fileName, "Format": fileURL.pathExtension.uppercased()]
        )
    }

    nonisolated private static func artworkFileName(for fileName: String) -> String {
        let digest = SHA256.hash(data: Data(fileName.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "local-\(hex.prefix(24)).img"
    }
}
