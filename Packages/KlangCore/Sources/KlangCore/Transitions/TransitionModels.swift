import Foundation

// MARK: - Modus

/// Übergänge zwischen zwei Titeln – angelehnt an „Überblenden“ und „AutoMix“ bei Apple Music.
public enum TransitionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Lückenlos: Titel folgen ohne Überblendung direkt aufeinander.
    case off
    /// Klassische Überblendung mit fester, einstellbarer Dauer.
    case crossfade
    /// Passt jeden Übergang an die Musik an: entfernt Stille, nutzt Ausblendungen und Intros,
    /// gleicht Lautstärke und Tempo an und setzt den neuen Titel auf den Schlag.
    case automix

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Aus"
        case .crossfade: return "Überblenden"
        case .automix: return "AutoMix"
        }
    }
}

// MARK: - Analyse-Ergebnisse

/// Taktraster eines Abschnitts: Tempo und Lage der Schläge.
public struct BeatGrid: Codable, Hashable, Sendable {
    /// Tempo in Schlägen pro Minute.
    public var bpm: Double
    /// Zeitpunkt eines Schlags (Sekunden). Das Bezugssystem hängt vom Abschnitt ab:
    /// beim Songanfang ab Dateianfang, beim Songende in Sekunden **vor** dem Dateiende.
    public var anchor: Double
    /// 0…1 – wie deutlich und gleichmäßig der Puls ist.
    public var confidence: Double

    public init(bpm: Double, anchor: Double, confidence: Double) {
        self.bpm = bpm
        self.anchor = anchor
        self.confidence = confidence
    }

    /// Abstand zweier Schläge in Sekunden.
    public var period: Double { 60 / bpm }

    /// Erster Schlag zum Zeitpunkt `time` oder danach.
    public func nextBeat(atOrAfter time: Double) -> Double {
        let steps = ((time - anchor) / period - 1e-9).rounded(.up)
        return anchor + steps * period
    }

    /// Der Schlag, der `time` am nächsten liegt.
    public func nearestBeat(to time: Double) -> Double {
        anchor + ((time - anchor) / period).rounded() * period
    }

    /// Rechnet ein Raster „Sekunden vor dem Ende“ in „Sekunden ab Anfang“ um (bei bekannter Dauer).
    public func fromEnd(duration: Double) -> BeatGrid {
        BeatGrid(bpm: bpm, anchor: duration - anchor, confidence: confidence)
    }
}

/// Analyse des Songanfangs (Zeiten in Sekunden ab Dateianfang).
public struct TransitionHead: Codable, Hashable, Sendable {
    /// Erster hörbarer Moment – davor liegt Stille, die übersprungen werden kann.
    public var audibleStart: Double
    /// Ab hier spielt der Titel mit voller Lautstärke (Ende eines Einblendens oder leisen Intros).
    public var fullLevelStart: Double
    /// Typischer Pegel des Abschnitts in dBFS (80. Perzentil der Kurzzeit-Lautheit).
    public var loudness: Double
    public var beat: BeatGrid?
    /// Länge des analysierten Abschnitts in Sekunden.
    public var analyzedDuration: Double

    public init(audibleStart: Double, fullLevelStart: Double, loudness: Double, beat: BeatGrid?, analyzedDuration: Double) {
        self.audibleStart = audibleStart
        self.fullLevelStart = fullLevelStart
        self.loudness = loudness
        self.beat = beat
        self.analyzedDuration = analyzedDuration
    }

    /// Länge eines leisen Intros bzw. Einblendens.
    public var introLength: Double { max(0, fullLevelStart - audibleStart) }
}

/// Analyse des Songendes. Alle Zeiten in Sekunden **vor dem Dateiende** – so bleiben sie korrekt,
/// auch wenn nur das Dateiende geladen wurde und die genaue Gesamtdauer unbekannt war.
public struct TransitionTail: Codable, Hashable, Sendable {
    /// Stille am Ende: so lange vor dem Dateiende ist zuletzt etwas zu hören.
    public var silenceBeforeEnd: Double
    /// Letzter Moment mit voller Lautstärke – hier beginnt das Ausblenden bzw. Ausklingen.
    public var fullLevelBeforeEnd: Double
    /// `true`, wenn der Titel über mindestens 2,5 Sekunden ausblendet oder ausklingt (statt hart zu enden).
    public var isFadeOut: Bool
    public var loudness: Double
    /// Taktraster, Anker in Sekunden vor dem Dateiende.
    public var beat: BeatGrid?
    public var analyzedDuration: Double

    public init(silenceBeforeEnd: Double, fullLevelBeforeEnd: Double, isFadeOut: Bool, loudness: Double, beat: BeatGrid?, analyzedDuration: Double) {
        self.silenceBeforeEnd = silenceBeforeEnd
        self.fullLevelBeforeEnd = fullLevelBeforeEnd
        self.isFadeOut = isFadeOut
        self.loudness = loudness
        self.beat = beat
        self.analyzedDuration = analyzedDuration
    }

    /// Dauer des Ausblendens bzw. Ausklingens bis zur Stille.
    public var decayLength: Double { max(0, fullLevelBeforeEnd - silenceBeforeEnd) }
}

/// Übergangsprofil eines Titels (wird pro Titel zwischengespeichert).
public struct TransitionProfile: Codable, Hashable, Sendable {
    /// Bei Änderungen am Analyseverfahren erhöhen – ältere Profile werden dann neu berechnet.
    public static let currentVersion = 1

    public var version: Int
    public var head: TransitionHead?
    public var tail: TransitionTail?

    public init(version: Int = TransitionProfile.currentVersion, head: TransitionHead? = nil, tail: TransitionTail? = nil) {
        self.version = version
        self.head = head
        self.tail = tail
    }

    public var isCurrent: Bool { version == Self.currentVersion }
}

// MARK: - Plan

/// Konkreter Ablauf eines Übergangs von Titel A zu Titel B.
public struct TransitionPlan: Codable, Hashable, Sendable {
    public enum Style: String, Codable, Sendable {
        /// Gleichmäßige Überblendung mit konstanter Leistung.
        case crossfade
        /// Titel A klingt größtenteils von selbst aus, Titel B setzt darunter ein.
        case blend
        /// Titel A spielt bis zu seinem (harten) Ende voll weiter, B beginnt mit leisem Intro darunter.
        case overlay
        /// Kurzer, nahtloser Anschluss: nur Stille wird entfernt, die Überblendung ist nicht hörbar.
        case cut
    }

    public var style: Style
    /// Position in Titel A (Sekunden ab Anfang), an der Titel B einsetzt.
    public var startTime: Double
    /// Dauer der Überlappung in Sekunden (Echtzeit).
    public var duration: Double
    /// Startposition in Titel B (übersprungene Stille am Anfang).
    public var incomingStart: Double
    /// Wiedergaberate von Titel B während des Übergangs (Tempoangleich, 1 = unverändert).
    /// Danach kehrt die Rate unauffällig zu 1 zurück.
    public var incomingRate: Double
    /// Lautstärkefaktor für Titel B während des Übergangs (≤ 1, Pegelangleich).
    /// Danach wird er über einige Sekunden auf 1 geführt.
    public var incomingGain: Double
    /// Ob Titel B eingeblendet wird (bei leisem Intro setzt er direkt ein).
    public var fadesInIncoming: Bool
    /// Ob die Schläge beider Titel übereinanderliegen.
    public var isBeatMatched: Bool

    public init(
        style: Style,
        startTime: Double,
        duration: Double,
        incomingStart: Double,
        incomingRate: Double = 1,
        incomingGain: Double = 1,
        fadesInIncoming: Bool = true,
        isBeatMatched: Bool = false
    ) {
        self.style = style
        self.startTime = startTime
        self.duration = duration
        self.incomingStart = incomingStart
        self.incomingRate = incomingRate
        self.incomingGain = incomingGain
        self.fadesInIncoming = fadesInIncoming
        self.isBeatMatched = isBeatMatched
    }

    /// Position in Titel A, an der er endgültig verstummt.
    public var endTime: Double { startTime + duration }

    /// Kürzeste Einblendung, damit der Einsatz nie knackt.
    static let minimumRamp = 0.12

    /// Lautstärken von Titel A und Titel B bei Fortschritt 0…1 (ohne Pegelangleich).
    public func gains(at progress: Double) -> (outgoing: Double, incoming: Double) {
        let x = min(max(progress, 0), 1)
        let rampIn = duration > 0 ? min(1, x * duration / Self.minimumRamp) : 1
        switch style {
        case .crossfade, .cut:
            return (cos(x * .pi / 2), sin(x * .pi / 2))
        case .blend:
            let outgoing = cos(x * x * .pi / 2)
            let incoming = fadesInIncoming ? sin(min(1, x / 0.6) * .pi / 2) : rampIn
            return (outgoing, incoming)
        case .overlay:
            // A bleibt voll und wird nur in den letzten 15 % weich abgesenkt.
            let outgoing = x < 0.85 ? 1 : cos((x - 0.85) / 0.15 * .pi / 2)
            let incoming = fadesInIncoming ? sin(x * .pi / 2) : rampIn
            return (outgoing, incoming)
        }
    }
}
