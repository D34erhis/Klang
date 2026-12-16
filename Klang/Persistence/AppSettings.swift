import SwiftUI
import KlangCore

/// Bereiche der Mediathek (Reihenfolge und Sichtbarkeit sind einstellbar).
enum LibrarySection: String, CaseIterable, Identifiable, Codable, Hashable {
    case playlists
    case artists
    case albums
    case songs
    case favorites
    case downloaded
    case stations
    case history
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playlists: return "Playlists"
        case .artists: return "Künstler:innen"
        case .albums: return "Alben"
        case .songs: return "Songs"
        case .favorites: return "Lieblingssongs"
        case .downloaded: return "Geladen"
        case .stations: return "Radiosender"
        case .history: return "Verlauf"
        case .local: return "Auf diesem iPhone"
        }
    }

    var symbolName: String {
        switch self {
        case .playlists: return "music.note.list"
        case .artists: return "music.mic"
        case .albums: return "square.stack"
        case .songs: return "music.note"
        case .favorites: return "star"
        case .downloaded: return "arrow.down.circle"
        case .stations: return "antenna.radiowaves.left.and.right"
        case .history: return "clock.arrow.circlepath"
        case .local: return "iphone"
        }
    }
}

/// Alle Nutzereinstellungen (in UserDefaults; API-Schlüssel liegen in der Keychain).
@MainActor
@Observable
final class AppSettings {
    enum Appearance: String, CaseIterable, Identifiable {
        case system
        case light
        case dark

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .system: return "Automatisch"
            case .light: return "Hell"
            case .dark: return "Dunkel"
            }
        }

        var colorScheme: ColorScheme? {
            switch self {
            case .system: return nil
            case .light: return .light
            case .dark: return .dark
            }
        }
    }

    enum AccentChoice: String, CaseIterable, Identifiable {
        case klang
        case coral
        case violet
        case blue
        case teal
        case green
        case orange

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .klang: return "Rot"
            case .coral: return "Koralle"
            case .violet: return "Violett"
            case .blue: return "Blau"
            case .teal: return "Türkis"
            case .green: return "Grün"
            case .orange: return "Orange"
            }
        }

        var color: Color {
            switch self {
            case .klang: return Color(hex: "#FF2E5B")
            case .coral: return Color(hex: "#FF6F61")
            case .violet: return Color(hex: "#8E5CF7")
            case .blue: return Color(hex: "#0A84FF")
            case .teal: return Color(hex: "#14B8A6")
            case .green: return Color(hex: "#30C759")
            case .orange: return Color(hex: "#FF9500")
            }
        }
    }

    private enum Keys {
        static let appearance = "settings.appearance"
        static let accent = "settings.accent"
        static let sources = "settings.enabledSources"
        static let autoplay = "settings.autoplay"
        static let recordHistory = "settings.recordHistory"
        static let animatedBackground = "settings.animatedBackground"
        static let downloadOverCellular = "settings.downloadOverCellular"
        static let radioCountry = "settings.radioCountry"
        static let librarySections = "settings.librarySections"
        static let hiddenLibrarySections = "settings.hiddenLibrarySections"
        static let didShowWelcome = "settings.didShowWelcome"
        static let losslessStreaming = "settings.losslessStreaming"
        static let losslessOnCellular = "settings.losslessOnCellular"
        static let losslessDownloads = "settings.losslessDownloads"
        static let resumeOnReconnect = "settings.resumeOnReconnect"
        static let announceOutputChanges = "settings.announceOutputChanges"
        static let transitionMode = "settings.transitionMode"
        static let lastTransitionMode = "settings.lastTransitionMode"
        static let crossfadeDuration = "settings.crossfadeDuration"
        static let appleMusicIntroduced = "settings.appleMusicIntroduced"
    }

    private let defaults: UserDefaults

    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    var accent: AccentChoice {
        didSet { defaults.set(accent.rawValue, forKey: Keys.accent) }
    }

    /// Aktivierte Musikquellen.
    var enabledSources: Set<MusicSource> {
        didSet { defaults.set(enabledSources.map(\.rawValue).sorted(), forKey: Keys.sources) }
    }

    /// Nach dem Ende der Warteschlange ähnliche Musik weiterspielen (∞).
    var autoplay: Bool {
        didSet { defaults.set(autoplay, forKey: Keys.autoplay) }
    }

    /// Wiedergabeverlauf lokal speichern (Grundlage für Empfehlungen).
    var recordHistory: Bool {
        didSet { defaults.set(recordHistory, forKey: Keys.recordHistory) }
    }

    /// Animierter Farbverlauf im Player.
    var animatedBackground: Bool {
        didSet { defaults.set(animatedBackground, forKey: Keys.animatedBackground) }
    }

    var downloadOverCellular: Bool {
        didSet { defaults.set(downloadOverCellular, forKey: Keys.downloadOverCellular) }
    }

    /// Land für „Radio in deiner Nähe“ (ISO-Code).
    var radioCountryCode: String {
        didSet { defaults.set(radioCountryCode, forKey: Keys.radioCountry) }
    }

    var librarySectionOrder: [LibrarySection] {
        didSet { defaults.set(librarySectionOrder.map(\.rawValue), forKey: Keys.librarySections) }
    }

    var hiddenLibrarySections: Set<LibrarySection> {
        didSet { defaults.set(hiddenLibrarySections.map(\.rawValue), forKey: Keys.hiddenLibrarySections) }
    }

    var didShowWelcome: Bool {
        didSet { defaults.set(didShowWelcome, forKey: Keys.didShowWelcome) }
    }

    /// Verlustfreie Versionen (FLAC) streamen, wenn die Quelle sie anbietet.
    var losslessStreaming: Bool {
        didSet { defaults.set(losslessStreaming, forKey: Keys.losslessStreaming) }
    }

    /// Lossless auch über Mobilfunk (etwa 5–10× mehr Daten).
    var losslessOnCellular: Bool {
        didSet { defaults.set(losslessOnCellular, forKey: Keys.losslessOnCellular) }
    }

    /// Downloads in verlustfreier Qualität speichern (deutlich mehr Speicherplatz).
    var losslessDownloads: Bool {
        didSet { defaults.set(losslessDownloads, forKey: Keys.losslessDownloads) }
    }

    /// Wiedergabe fortsetzen, wenn Kopfhörer oder Lautsprecher kurz nach dem Trennen wieder verbunden werden.
    var resumeOnReconnect: Bool {
        didSet { defaults.set(resumeOnReconnect, forKey: Keys.resumeOnReconnect) }
    }

    /// Kurzer Hinweis, wenn ein Bluetooth-/AirPlay-Gerät verbunden wird.
    var announceOutputChanges: Bool {
        didSet { defaults.set(announceOutputChanges, forKey: Keys.announceOutputChanges) }
    }

    /// Übergänge zwischen Titeln: lückenlos, Überblenden oder AutoMix (Standard, wie bei Apple Music).
    var transitionMode: TransitionMode {
        didSet {
            defaults.set(transitionMode.rawValue, forKey: Keys.transitionMode)
            if transitionMode != .off {
                defaults.set(transitionMode.rawValue, forKey: Keys.lastTransitionMode)
            }
        }
    }

    /// Dauer für „Überblenden“ in Sekunden (1–12).
    var crossfadeDuration: Double {
        didSet { defaults.set(crossfadeDuration, forKey: Keys.crossfadeDuration) }
    }

    /// Schaltet Übergänge aus bzw. wieder auf die zuletzt gewählte Art (Schalter in der Warteschlange).
    func toggleTransitions() {
        if transitionMode == .off {
            transitionMode = TransitionMode(rawValue: defaults.string(forKey: Keys.lastTransitionMode) ?? "") ?? .automix
        } else {
            transitionMode = .off
        }
    }

    /// Darf gerade verlustfrei gestreamt werden?
    func allowsLosslessStreaming(onExpensiveNetwork isExpensive: Bool) -> Bool {
        losslessStreaming && (!isExpensive || losslessOnCellular)
    }

    /// Ist eine Jamendo-Client-ID hinterlegt? (Der Schlüssel selbst liegt nur in der Keychain.)
    private(set) var hasJamendoKey: Bool

    /// Ist eine Spotify-Client-ID für die Mediathek-Übertragung hinterlegt? (Nur in der Keychain.)
    private(set) var hasSpotifyClientID: Bool

    /// Speichert oder entfernt die Spotify-Client-ID (Keychain).
    func setSpotifyClientID(_ clientID: String?) {
        CredentialStore.shared.spotifyClientID = clientID
        hasSpotifyClientID = CredentialStore.shared.spotifyClientID != nil
    }

    /// Speichert oder entfernt die Jamendo-Client-ID (Keychain) und leert die Katalog-Caches.
    func setJamendoClientID(_ clientID: String?) {
        CredentialStore.shared.jamendoClientID = clientID
        hasJamendoKey = CredentialStore.shared.jamendoClientID != nil
        Task { await MusicCatalog.shared.clearCaches() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        accent = AccentChoice(rawValue: defaults.string(forKey: Keys.accent) ?? "") ?? .klang

        if let raw = defaults.stringArray(forKey: Keys.sources) {
            var stored = Set(raw.compactMap(MusicSource.init(rawValue:)))
            // Apple Music kam mit einem Update dazu: einmalig einschalten (abspielen nur mit eigenem Abo).
            if !defaults.bool(forKey: Keys.appleMusicIntroduced) {
                stored.insert(.appleMusic)
            }
            enabledSources = stored
        } else {
            enabledSources = [.appleMusic, .audius, .openverse, .jamendo, .internetArchive, .radioBrowser]
        }
        defaults.set(true, forKey: Keys.appleMusicIntroduced)

        autoplay = defaults.object(forKey: Keys.autoplay) as? Bool ?? true
        recordHistory = defaults.object(forKey: Keys.recordHistory) as? Bool ?? true
        animatedBackground = defaults.object(forKey: Keys.animatedBackground) as? Bool ?? true
        downloadOverCellular = defaults.object(forKey: Keys.downloadOverCellular) as? Bool ?? false
        radioCountryCode = defaults.string(forKey: Keys.radioCountry)
            ?? Locale.current.region?.identifier
            ?? "DE"

        let storedOrder = (defaults.stringArray(forKey: Keys.librarySections) ?? []).compactMap(LibrarySection.init(rawValue:))
        let missing = LibrarySection.allCases.filter { !storedOrder.contains($0) }
        librarySectionOrder = storedOrder + missing
        hiddenLibrarySections = Set((defaults.stringArray(forKey: Keys.hiddenLibrarySections) ?? []).compactMap(LibrarySection.init(rawValue:)))
        didShowWelcome = defaults.bool(forKey: Keys.didShowWelcome)
        losslessStreaming = defaults.object(forKey: Keys.losslessStreaming) as? Bool ?? true
        losslessOnCellular = defaults.object(forKey: Keys.losslessOnCellular) as? Bool ?? false
        losslessDownloads = defaults.object(forKey: Keys.losslessDownloads) as? Bool ?? false
        resumeOnReconnect = defaults.object(forKey: Keys.resumeOnReconnect) as? Bool ?? false
        announceOutputChanges = defaults.object(forKey: Keys.announceOutputChanges) as? Bool ?? true
        transitionMode = TransitionMode(rawValue: defaults.string(forKey: Keys.transitionMode) ?? "") ?? .automix
        let storedCrossfade = defaults.object(forKey: Keys.crossfadeDuration) as? Double ?? 6
        crossfadeDuration = min(max(storedCrossfade, TransitionPlanner.crossfadeRange.lowerBound), TransitionPlanner.crossfadeRange.upperBound)
        hasJamendoKey = CredentialStore.shared.jamendoClientID != nil
        hasSpotifyClientID = CredentialStore.shared.spotifyClientID != nil
    }

    var visibleLibrarySections: [LibrarySection] {
        librarySectionOrder.filter { !hiddenLibrarySections.contains($0) }
    }

    func isEnabled(_ source: MusicSource) -> Bool {
        enabledSources.contains(source)
    }

    func setSource(_ source: MusicSource, enabled: Bool) {
        if enabled {
            enabledSources.insert(source)
        } else {
            enabledSources.remove(source)
        }
    }

    /// Länder für die Radio-Auswahl.
    static let radioCountries: [(code: String, name: String)] = [
        ("DE", "Deutschland"), ("AT", "Österreich"), ("CH", "Schweiz"), ("NL", "Niederlande"),
        ("BE", "Belgien"), ("FR", "Frankreich"), ("GB", "Großbritannien"), ("IE", "Irland"),
        ("IT", "Italien"), ("ES", "Spanien"), ("PT", "Portugal"), ("PL", "Polen"),
        ("CZ", "Tschechien"), ("DK", "Dänemark"), ("SE", "Schweden"), ("NO", "Norwegen"),
        ("FI", "Finnland"), ("GR", "Griechenland"), ("TR", "Türkei"), ("US", "USA"),
        ("CA", "Kanada"), ("BR", "Brasilien"), ("MX", "Mexiko"), ("JP", "Japan"), ("AU", "Australien")
    ]

    static func countryName(for code: String) -> String {
        radioCountries.first { $0.code == code.uppercased() }?.name ?? code.uppercased()
    }
}
