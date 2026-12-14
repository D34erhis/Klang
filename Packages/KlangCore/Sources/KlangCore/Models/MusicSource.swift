import Foundation

/// Alle legalen, frei zugänglichen Musikquellen, die Klang unterstützt.
public enum MusicSource: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    /// Audius – dezentrale Streaming-Plattform, Künstler:innen laden ihre Musik selbst hoch
    /// und geben sie über die offene API zum Streamen frei.
    case audius
    /// Jamendo – über 600.000 Titel unter Creative-Commons-Lizenzen (optional mit eigener Client-ID).
    case jamendo
    /// Internet Archive – Netlabel-Veröffentlichungen (CC) und das Live Music Archive.
    case internetArchive
    /// Openverse – offener Index für CC-lizenzierte Audiodateien (u. a. Jamendo-Katalog ohne Schlüssel).
    case openverse
    /// Radio Browser – Community-Verzeichnis öffentlich frei empfangbarer Internetradio-Sender.
    case radioBrowser
    /// Lokal importierte Dateien des Nutzers.
    case local

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .audius: return "Audius"
        case .jamendo: return "Jamendo"
        case .internetArchive: return "Internet Archive"
        case .openverse: return "Openverse"
        case .radioBrowser: return "Radio Browser"
        case .local: return "Auf diesem iPhone"
        }
    }

    /// SF-Symbol-Name für die Quelle.
    public var symbolName: String {
        switch self {
        case .audius: return "waveform"
        case .jamendo: return "music.note.house"
        case .internetArchive: return "building.columns"
        case .openverse: return "globe.europe.africa"
        case .radioBrowser: return "antenna.radiowaves.left.and.right"
        case .local: return "iphone"
        }
    }

    public var websiteURL: URL? {
        switch self {
        case .audius: return URL(string: "https://audius.co")
        case .jamendo: return URL(string: "https://www.jamendo.com")
        case .internetArchive: return URL(string: "https://archive.org/details/audio")
        case .openverse: return URL(string: "https://openverse.org")
        case .radioBrowser: return URL(string: "https://www.radio-browser.info")
        case .local: return nil
        }
    }

    /// Kurze Beschreibung der Lizenz-/Rechtegrundlage für die Einstellungen.
    public var licenseSummary: String {
        switch self {
        case .audius:
            return "Künstler:innen veröffentlichen ihre Musik selbst und geben sie über die offene Audius-API zum Streamen frei."
        case .jamendo:
            return "Unabhängige Musik unter Creative-Commons-Lizenzen. Für den vollen Katalog wird eine kostenlose Client-ID benötigt."
        case .internetArchive:
            return "Creative-Commons-Netlabels und das Live Music Archive mit Konzertmitschnitten von tauschfreundlichen Bands."
        case .openverse:
            return "Offener Suchindex für Creative-Commons-Audio (u. a. Jamendo) – ohne Anmeldung nutzbar."
        case .radioBrowser:
            return "Verzeichnis öffentlicher Internetradio-Streams, die von den Sendern selbst frei angeboten werden."
        case .local:
            return "Deine eigenen, importierten Musikdateien."
        }
    }

    /// Quellen, die als durchsuchbarer Musikkatalog dienen.
    public static let catalogSources: [MusicSource] = [.audius, .openverse, .jamendo, .internetArchive]
}
