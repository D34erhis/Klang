import Foundation

/// Zentrale Verwaltung aller Speicherorte der App.
///
/// Es werden nur **relative Dateinamen** in der Datenbank gespeichert, weil sich der absolute
/// Pfad des App-Containers bei Updates ändern kann.
enum FileLocations {
    /// URL-Schema für lokal gespeicherte Cover (wird vom `ImagePipeline` aufgelöst).
    static let localArtworkScheme = "klang-artwork"

    static var applicationSupport: URL {
        ensure(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }

    static var documents: URL {
        ensure(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    static var caches: URL {
        ensure(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])
    }

    /// Importierte Musik – sichtbar in der Dateien-App unter „Auf meinem iPhone › Klang“.
    static var importedMusic: URL {
        ensure(documents.appendingPathComponent("Klang Musik", isDirectory: true))
    }

    /// Offline geladene Titel (nicht im iCloud-Backup).
    static var downloads: URL {
        let url = ensure(applicationSupport.appendingPathComponent("Downloads", isDirectory: true))
        excludeFromBackup(url)
        return url
    }

    /// Eingebettete Cover importierter Dateien.
    static var artwork: URL {
        ensure(applicationSupport.appendingPathComponent("Artwork", isDirectory: true))
    }

    /// Bild-Cache für Cover aus dem Netz.
    static var imageCache: URL {
        ensure(caches.appendingPathComponent("ArtworkCache", isDirectory: true))
    }

    /// Gespeicherter Wiedergabezustand (Warteschlange, Position).
    static var playbackStateFile: URL {
        applicationSupport.appendingPathComponent("playback-state.json")
    }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }

    /// URL für ein lokal gespeichertes Cover.
    static func localArtworkURL(fileName: String) -> URL? {
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? fileName
        return URL(string: "\(localArtworkScheme)://local/\(encoded)")
    }

    /// Löst `klang-artwork://`-URLs in Dateipfade auf.
    static func resolveLocalArtwork(_ url: URL) -> URL? {
        guard url.scheme == localArtworkScheme else { return nil }
        return artwork.appendingPathComponent(url.lastPathComponent)
    }

    /// Gesamtgröße eines Ordners in Bytes.
    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    /// Erzeugt einen eindeutigen Dateinamen in einem Ordner („Song (2).mp3“).
    static func uniqueFileName(for original: String, in directory: URL) -> String {
        let base = (original as NSString).deletingPathExtension
        let ext = (original as NSString).pathExtension
        var candidate = original
        var counter = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        return candidate
    }
}
