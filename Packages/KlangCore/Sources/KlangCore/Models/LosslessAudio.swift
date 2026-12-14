import Foundation

/// Erkennung und Ableitung verlustfreier Audio-Varianten.
public enum LosslessAudio {
    /// Dateiendungen, die AVFoundation verlustfrei abspielt.
    /// (ALAC steckt meist in `.m4a` und wird erst beim Abspielen am Codec erkannt.)
    public static let fileExtensions: Set<String> = ["flac", "wav", "wave", "aif", "aiff", "aifc"]

    /// Formate des Internet Archive, die verlustfrei und mit AVFoundation abspielbar sind.
    /// („Shorten“ ist zwar verlustfrei, wird von iOS aber nicht unterstützt.)
    public static let archiveFormats: Set<String> = ["Flac", "24bit Flac", "Apple Lossless Audio", "WAVE", "AIFF"]

    /// Ist die Datei bzw. URL an der Endung als verlustfrei erkennbar?
    public static func isLosslessFile(_ url: URL?) -> Bool {
        guard let ext = url?.pathExtension.lowercased(), !ext.isEmpty else { return false }
        return fileExtensions.contains(ext)
    }

    public static func isLosslessFileName(_ name: String?) -> Bool {
        guard let name, let dot = name.lastIndex(of: ".") else { return false }
        return fileExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// Jamendo-Speicheradressen (`https://prod-1.storage.jamendo.com/?trackid=…&format=mp32`)
    /// gibt es auch als FLAC (`format=flac`, 16 Bit/44,1 kHz).
    public static func jamendoFLACURL(for url: URL?) -> URL? {
        guard let url,
              let host = url.host?.lowercased(), host.hasSuffix("jamendo.com"),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              var items = components.queryItems,
              let index = items.firstIndex(where: { $0.name.lowercased() == "format" }),
              let value = items[index].value?.lowercased(),
              value.hasPrefix("mp3") || value == "ogg" else { return nil }
        items[index].value = "flac"
        components.queryItems = items
        return components.url
    }
}

extension Track {
    /// Verlustfreie Stream-Adresse – auch für ältere gespeicherte Jamendo-Titel ohne eigenes Feld.
    public var resolvedLosslessURL: URL? {
        if let losslessStreamURL { return losslessStreamURL }
        guard source == .jamendo || source == .openverse else { return nil }
        return LosslessAudio.jamendoFLACURL(for: streamURL)
    }

    /// Gibt es diesen Titel verlustfrei (eigene Lossless-Adresse, verlustfreier Stream oder lokale Datei)?
    public var hasLosslessSource: Bool {
        resolvedLosslessURL != nil
            || LosslessAudio.isLosslessFile(streamURL)
            || LosslessAudio.isLosslessFileName(localFileName)
    }
}
