import Foundation

/// Alle legalen Musikquellen der App: frei zugängliche Kataloge und – mit eigenem Abo – Apple Music.
public enum MusicSource: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    /// Apple Music – Katalog über die öffentliche iTunes-Suche. Ganze Titel spielt die Musik-App
    /// von Apple mit dem eigenen Apple-Music-Abo ab; die App selbst lädt keine Audiodaten.
    case appleMusic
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
        case .appleMusic: return "Apple Music"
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
        case .appleMusic: return "music.note"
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
        case .appleMusic: return URL(string: "https://music.apple.com")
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
        case .appleMusic:
            return "Der Katalog von Apple Music mit Alben großer Labels. Abgespielt wird über die Musik-App von Apple mit deinem eigenen Apple-Music-Abo – ohne Abo sind keine ganzen Titel möglich."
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
    public static let catalogSources: [MusicSource] = [.appleMusic, .audius, .openverse, .jamendo, .internetArchive]

    /// Titel dieser Quelle spielt die Musik-App von Apple (über das Abo), nicht der eigene Player.
    public var isPlayedBySystemMusicApp: Bool { self == .appleMusic }
}
