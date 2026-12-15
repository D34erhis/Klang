import Foundation

/// Plant den Übergang zwischen zwei Titeln aus ihren Profilen.
///
/// * **Überblenden** – feste Dauer (1–12 s), Stille am Ende/Anfang wird entfernt.
/// * **AutoMix** – richtet sich nach der Musik:
///   - blendet Titel A **aus**, startet Titel B in dessen Ausklang,
///   - endet A **hart**, setzt B direkt an (Stille entfernt) bzw. legt ein leises Intro darunter,
///   - gleicht die Lautstärke an (lauteres B wird zunächst abgesenkt),
///   - passt das Tempo von B (bis ±6 %) an und legt die Schläge übereinander.
public enum TransitionPlanner {
    public struct Input: Sendable {
        public var mode: TransitionMode
        /// Dauer für den Modus „Überblenden“ (Sekunden).
        public var crossfadeDuration: Double
        /// Tatsächliche Dauer von Titel A.
        public var outgoingDuration: Double
        /// Dauer von Titel B, falls bekannt.
        public var incomingDuration: Double?
        public var tail: TransitionTail?
        public var head: TransitionHead?

        public init(
            mode: TransitionMode,
            crossfadeDuration: Double = 6,
            outgoingDuration: Double,
            incomingDuration: Double?,
            tail: TransitionTail?,
            head: TransitionHead?
        ) {
            self.mode = mode
            self.crossfadeDuration = crossfadeDuration
            self.outgoingDuration = outgoingDuration
            self.incomingDuration = incomingDuration
            self.tail = tail
            self.head = head
        }
    }

    /// Einstellbarer Bereich für „Überblenden“.
    public static let crossfadeRange: ClosedRange<Double> = 1...12
    /// Mindestsicherheit des Taktrasters für den Schlag-Angleich.
    public static let beatConfidence = 0.45
    /// Größte Tempoanpassung für den Schlag-Angleich (±6 %).
    public static let maximumTempoChange = 0.06
    /// Stärkste Absenkung beim Pegelangleich (−6 dB).
    public static let minimumGain = 0.5
    /// Höchstens so viel wird vom Ende eines Titels abgeschnitten (inklusive Stille).
    public static let maximumCut = 45.0
    /// Titel unter dieser Länge werden nicht überblendet.
    public static let minimumTrackLength = 30.0

    /// Plan für den Übergang – `nil`, wenn kein Übergang stattfinden soll (Modus aus, ungültige Dauer).
    public static func plan(_ input: Input) -> TransitionPlan? {
        guard input.mode != .off else { return nil }
        let outgoing = input.outgoingDuration
        guard outgoing.isFinite, outgoing >= minimumTrackLength else { return nil }
        if let incoming = input.incomingDuration, incoming.isFinite, incoming < minimumTrackLength { return nil }

        // Stille am Ende von A und am Anfang von B.
        let silence = min(input.tail?.silenceBeforeEnd ?? 0, outgoing * 0.5)
        let audibleEnd = outgoing - silence
        let incomingLength = input.incomingDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        var incomingStart = 0.0
        if let start = input.head?.audibleStart, start > 0.05 {
            incomingStart = min(start, 12, (incomingLength ?? .infinity) * 0.25)
        }
        let longestOverlap = incomingLength.map { max(0.3, ($0 - incomingStart) * 0.5) } ?? 12
        let earliestStart = max(outgoing * 0.5, outgoing - maximumCut)

        func finish(_ plan: TransitionPlan) -> TransitionPlan {
            var plan = plan
            let planned = plan.startTime
            plan.startTime = max(plan.startTime, earliestStart)
            plan.startTime = min(plan.startTime, max(earliestStart, audibleEnd - 0.1))
            if abs(plan.startTime - planned) > 0.001 {
                // Verschoben: die Schläge liegen nicht mehr übereinander.
                plan.isBeatMatched = false
                plan.incomingRate = 1
            }
            plan.duration = min(max(0.1, audibleEnd - plan.startTime), longestOverlap)
            plan.startTime = TransitionAnalyzer.rounded(plan.startTime)
            plan.duration = TransitionAnalyzer.rounded(plan.duration)
            plan.incomingStart = TransitionAnalyzer.rounded(plan.incomingStart)
            return plan
        }

        switch input.mode {
        case .off:
            return nil
        case .crossfade:
            let duration = min(min(max(input.crossfadeDuration, crossfadeRange.lowerBound), crossfadeRange.upperBound), longestOverlap)
            return finish(TransitionPlan(style: .crossfade, startTime: audibleEnd - duration, duration: duration, incomingStart: incomingStart))
        case .automix:
            break
        }

        let tail = input.tail
        let head = input.head
        let gain = levelMatchGain(outgoing: tail?.loudness, incoming: head?.loudness)

        // Ohne Analyse: ruhige Überblendung über 4 Sekunden.
        guard tail != nil || head != nil else {
            return finish(TransitionPlan(style: .crossfade, startTime: audibleEnd - 4, duration: 4, incomingStart: incomingStart))
        }

        let softIntro = (head?.introLength ?? 0) >= 2
        var plan: TransitionPlan
        if let tail, tail.isFadeOut {
            // A blendet aus: B setzt im Ausklang ein.
            let decay = min(tail.decayLength, audibleEnd)
            let overlap = softIntro ? clamp(decay * 0.6, 3, 12) : clamp(decay * 0.45, 2.5, 8)
            plan = TransitionPlan(
                style: .blend,
                startTime: audibleEnd - overlap,
                duration: overlap,
                incomingStart: incomingStart,
                incomingGain: gain,
                fadesInIncoming: !softIntro
            )
        } else if softIntro, let head {
            // A endet hart, B beginnt leise: das Intro läuft unter dem Ende von A.
            let overlap = clamp(head.introLength * 0.5, 1, 6)
            plan = TransitionPlan(
                style: .overlay,
                startTime: audibleEnd - overlap,
                duration: overlap,
                incomingStart: incomingStart,
                incomingGain: gain,
                fadesInIncoming: false
            )
        } else if tail == nil {
            // Ende unbekannt: ruhige Überblendung.
            plan = TransitionPlan(style: .crossfade, startTime: audibleEnd - 4, duration: 4, incomingStart: incomingStart, incomingGain: gain)
        } else {
            // Hartes Ende, kräftiger Anfang: nahtlos anschließen.
            plan = TransitionPlan(style: .cut, startTime: audibleEnd - 0.35, duration: 0.35, incomingStart: incomingStart, incomingGain: gain)
        }

        if plan.duration >= 2.5, let outgoingBeat = tail?.beat, let incomingBeat = head?.beat {
            plan = beatMatched(plan, outgoingBeat: outgoingBeat.fromEnd(duration: outgoing), incomingBeat: incomingBeat)
        }
        return finish(plan)
    }

    /// Tempo und Schläge angleichen (wenn beide Raster sicher sind und die Tempi zusammenpassen).
    static func beatMatched(_ plan: TransitionPlan, outgoingBeat: BeatGrid, incomingBeat: BeatGrid) -> TransitionPlan {
        guard outgoingBeat.confidence >= beatConfidence, incomingBeat.confidence >= beatConfidence,
              let rate = matchingRate(outgoingBPM: outgoingBeat.bpm, incomingBPM: incomingBeat.bpm) else { return plan }
        var plan = plan
        // Erster Schlag von B ab der Startposition – er soll auf einen Schlag von A fallen.
        let firstBeat = incomingBeat.nextBeat(atOrAfter: plan.incomingStart)
        let delay = (firstBeat - plan.incomingStart) / rate
        let aligned = outgoingBeat.nearestBeat(to: plan.startTime + delay) - delay
        plan.duration += plan.startTime - aligned
        plan.startTime = aligned
        plan.incomingRate = rate
        plan.isBeatMatched = true
        return plan
    }

    /// Rate für Titel B, damit sein Tempo (auch halb/doppelt) zu Titel A passt; `nil`, wenn mehr als ±6 % nötig wären.
    public static func matchingRate(outgoingBPM: Double, incomingBPM: Double) -> Double? {
        guard outgoingBPM > 0, incomingBPM > 0 else { return nil }
        let octaves = log2(outgoingBPM / incomingBPM).rounded()
        let folded = incomingBPM * pow(2, octaves)
        let rate = outgoingBPM / folded
        guard abs(rate - 1) <= maximumTempoChange else { return nil }
        return abs(rate - 1) < 0.004 ? 1 : (rate * 10_000).rounded() / 10_000
    }

    /// Lautstärkefaktor für Titel B: ist er lauter als A, wird er zunächst abgesenkt (höchstens −6 dB).
    public static func levelMatchGain(outgoing: Double?, incoming: Double?) -> Double {
        guard let outgoing, let incoming else { return 1 }
        let difference = outgoing - incoming
        guard difference < -1 else { return 1 }
        return max(minimumGain, (pow(10, difference / 20) * 1000).rounded() / 1000)
    }

    /// Ob zwischen zwei Titeln überhaupt übergeblendet werden soll.
    /// Aufeinanderfolgende Titel eines Albums bleiben lückenlos (Live-Alben, Konzeptalben, Klassik),
    /// sehr kurze Titel (Intros, Skits) werden nicht angeschnitten.
    public static func allowsTransition(from outgoing: Track, to incoming: Track) -> Bool {
        if let duration = outgoing.duration, duration < minimumTrackLength { return false }
        if let duration = incoming.duration, duration < minimumTrackLength { return false }
        if isAlbumSequence(outgoing, incoming) { return false }
        return true
    }

    static func isAlbumSequence(_ outgoing: Track, _ incoming: Track) -> Bool {
        let sameAlbum: Bool
        if let album = outgoing.albumID, let other = incoming.albumID {
            sameAlbum = album == other
        } else if let title = outgoing.albumTitle, let other = incoming.albumTitle {
            sameAlbum = title.caseInsensitiveCompare(other) == .orderedSame
                && outgoing.artistName.caseInsensitiveCompare(incoming.artistName) == .orderedSame
        } else {
            sameAlbum = false
        }
        guard sameAlbum, let number = outgoing.trackNumber, let next = incoming.trackNumber else { return false }
        return next == number + 1
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}
