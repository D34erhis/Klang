import Foundation
import KlangCore

/// Findet Songtexte – ausschließlich aus lizenzierten bzw. eigenen Quellen:
/// 1. vom Nutzer importierte LRC-/Textdateien,
/// 2. LRC-Begleitdateien neben importierter Musik,
/// 3. Songtexte, die die Quelle mitliefert (Jamendo) oder die in der Audiodatei eingebettet sind.
enum LyricsService {
    static var directory: URL {
        FileLocations.ensure(FileLocations.applicationSupport.appendingPathComponent("Lyrics", isDirectory: true))
    }

    private static func safeName(_ id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    }

    static func importedFileURL(for track: Track) -> URL {
        directory.appendingPathComponent(safeName(track.id) + ".lrc")
    }

    static func sidecarURL(for track: Track) -> URL? {
        guard let local = track.localFileName else { return nil }
        return FileLocations.importedMusic
            .appendingPathComponent(local)
            .deletingPathExtension()
            .appendingPathExtension("lrc")
    }

    static func readText(at url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        return String(data: data, encoding: .isoLatin1)
    }

    static func lyrics(for track: Track) -> Lyrics? {
        let candidates: [URL?] = [importedFileURL(for: track), sidecarURL(for: track)]
        for case let url? in candidates {
            if let text = readText(at: url), let parsed = LyricsParser.parse(text), !parsed.isEmpty {
                return parsed
            }
        }
        if let raw = track.lyrics, let parsed = LyricsParser.parse(raw), !parsed.isEmpty {
            return parsed
        }
        return nil
    }

    static func hasImportedLyrics(for track: Track) -> Bool {
        FileManager.default.fileExists(atPath: importedFileURL(for: track).path)
    }

    /// Übernimmt eine vom Nutzer gewählte LRC- oder Textdatei für einen Titel.
    @discardableResult
    static func importLyrics(from url: URL, for track: Track) throws -> Lyrics {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        guard let text = readText(at: url), let parsed = LyricsParser.parse(text), !parsed.isEmpty else {
            throw KlangError.fileSystem("Die Datei enthält keinen lesbaren Songtext.")
        }
        let destination = importedFileURL(for: track)
        try? FileManager.default.removeItem(at: destination)
        try text.write(to: destination, atomically: true, encoding: .utf8)
        return parsed
    }

    static func removeImportedLyrics(for track: Track) {
        try? FileManager.default.removeItem(at: importedFileURL(for: track))
    }
}
