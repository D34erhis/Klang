import Foundation

/// Analysiert Songanfang und Songende für saubere Übergänge.
///
/// Eingabe sind Mono-Samples (beliebige Abtastrate). Daraus entstehen im 10-ms-Raster
/// * eine Kurzzeit-Lautheit (400 ms) für Pegel, Ein- und Ausblenden,
/// * eine Kantenkurve (50 ms) für Stille am Anfang und Ende,
/// * eine Einsatzkurve (Anstiege im tiefen Band um 150 Hz plus Gesamtband) für Tempo und Schlaglage.
///
/// Das Verfahren ist bewusst einfach und deterministisch, braucht nur Foundation
/// und ist damit auch unter Linux vollständig testbar.
public enum TransitionAnalyzer {
    /// So viel vom Songanfang wird analysiert.
    public static let headSeconds: Double = 30
    /// So viel vom Songende wird analysiert.
    public static let tailSeconds: Double = 45

    /// Analysiert den Anfang eines Titels (Samples ab Dateianfang).
    public static func analyzeHead(samples: [Float], sampleRate: Double) -> TransitionHead? {
        guard let frames = AnalysisFrames(samples: samples, sampleRate: sampleRate),
              let loudness = frames.loudness else { return nil }
        let threshold = frames.audibleThreshold(loudness: loudness)
        guard let first = frames.edge.firstIndex(where: { $0 > threshold }) else { return nil }

        let hop = frames.hop
        let audibleStart = max(0, Double(first) * hop - 0.02)
        var fullIndex = first
        while fullIndex < frames.count, frames.level[fullIndex] < loudness - AnalysisFrames.fullLevelRange {
            fullIndex += 1
        }
        if fullIndex >= frames.count { fullIndex = first }
        let fullLevelStart = max(audibleStart, Double(fullIndex) * hop)

        let beatRange = first..<frames.count
        let beat = BeatTracker.estimate(onsets: frames.onsets[beatRange], hop: hop, startTime: Double(first) * hop)
        return TransitionHead(
            audibleStart: rounded(audibleStart),
            fullLevelStart: rounded(fullLevelStart),
            loudness: rounded(loudness),
            beat: beat,
            analyzedDuration: rounded(frames.duration)
        )
    }

    /// Analysiert das Ende eines Titels (die letzten Sekunden bis zum Dateiende).
    public static func analyzeTail(samples: [Float], sampleRate: Double) -> TransitionTail? {
        guard let frames = AnalysisFrames(samples: samples, sampleRate: sampleRate),
              let loudness = frames.loudness else { return nil }
        let threshold = frames.audibleThreshold(loudness: loudness)
        guard let last = frames.edge.lastIndex(where: { $0 > threshold }) else { return nil }

        let hop = frames.hop
        let duration = frames.duration
        let audibleEnd = min(duration, Double(last + 1) * hop + 0.05)
        var fullIndex = last
        while fullIndex >= 0, frames.level[fullIndex] < loudness - AnalysisFrames.fullLevelRange {
            fullIndex -= 1
        }
        if fullIndex < 0 { fullIndex = last }
        let fullLevelEnd = min(audibleEnd, Double(fullIndex + 1) * hop)
        let decay = audibleEnd - fullLevelEnd

        // Tempo aus den letzten (höchstens) 25 hörbaren Sekunden.
        let lower = max(0, last + 1 - Int(25 / hop))
        let beatStart = Double(lower) * hop
        var beat = BeatTracker.estimate(onsets: frames.onsets[lower...last], hop: hop, startTime: beatStart, anchorAtEnd: true)
        if var grid = beat {
            // In „Sekunden vor dem Ende“ umrechnen und auf eine Periode normieren.
            var anchor = (duration - grid.anchor).truncatingRemainder(dividingBy: grid.period)
            if anchor < 0 { anchor += grid.period }
            grid.anchor = rounded(anchor)
            beat = grid
        }

        return TransitionTail(
            silenceBeforeEnd: rounded(max(0, duration - audibleEnd)),
            fullLevelBeforeEnd: rounded(max(0, duration - fullLevelEnd)),
            isFadeOut: decay >= 2.5,
            loudness: rounded(loudness),
            beat: beat,
            analyzedDuration: rounded(duration)
        )
    }

    /// Kürzt auf Millisekunden (stabile, kompakte Profile im Cache).
    static func rounded(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }
}

// MARK: - Merkmale im 10-ms-Raster

struct AnalysisFrames {
    /// Angestrebte Rasterweite (10 ms).
    static let nominalHop = 0.01
    /// „Volle Lautstärke“ = höchstens so viele dB unter dem typischen Pegel.
    static let fullLevelRange = 6.0

    let count: Int
    let duration: Double
    /// Tatsächliche Rasterweite in Sekunden (ganze Samples, daher nicht exakt 10 ms).
    let hop: Double
    /// Kurzzeit-Pegel (50 ms, zentriert) in dBFS – für Stille.
    let edge: [Double]
    /// Lautheit (400 ms, zentriert) in dBFS – für Pegel und Blenden.
    let level: [Double]
    /// Einsatzstärke je Raster – für Tempo und Schlaglage.
    let onsets: [Double]

    init?(samples: [Float], sampleRate: Double) {
        guard sampleRate >= 4000, samples.count > 0 else { return nil }

        // Auf höchstens ~24 kHz verkleinern: für Pegel und Einsätze genügt das.
        let factor = max(1, Int(sampleRate / 22_050))
        let rate = sampleRate / Double(factor)
        let monoCount = samples.count / factor
        let hopSize = max(1, Int((rate * Self.nominalHop).rounded()))
        let frameCount = monoCount / hopSize
        guard frameCount >= 20 else { return nil }

        var full = [Double](repeating: 0, count: frameCount)
        var fullEnvelope = [Double](repeating: 0, count: frameCount)
        var lowEnvelope = [Double](repeating: 0, count: frameCount)
        // Zwei einpolige Tiefpässe bei 150 Hz (12 dB/Oktave): Bassdrum und Bass.
        let lowCoefficient = 1 - exp(-2 * Double.pi * 150 / rate)
        // Hüllkurven der Energie, zweifach bei 10 Hz geglättet: verhindert, dass schnelle
        // Schwebungen (etwa in gehaltenen Akkorden) im 10-ms-Raster als Rhythmus erscheinen.
        let envelopeCoefficient = 1 - exp(-2 * Double.pi * 10 / rate)
        var stage1 = 0.0
        var stage2 = 0.0
        var fullSmooth1 = 0.0
        var fullSmooth2 = 0.0
        var lowSmooth1 = 0.0
        var lowSmooth2 = 0.0
        samples.withUnsafeBufferPointer { source in
            for frame in 0..<frameCount {
                var energy = 0.0
                let base = frame * hopSize
                for k in 0..<hopSize {
                    let start = (base + k) * factor
                    var value: Float = 0
                    for j in 0..<factor { value += source[start + j] }
                    let x = Double(value) / Double(factor)
                    stage1 += lowCoefficient * (x - stage1)
                    stage2 += lowCoefficient * (stage1 - stage2)
                    let squared = x * x
                    let lowSquared = stage2 * stage2
                    energy += squared
                    fullSmooth1 += envelopeCoefficient * (squared - fullSmooth1)
                    fullSmooth2 += envelopeCoefficient * (fullSmooth1 - fullSmooth2)
                    lowSmooth1 += envelopeCoefficient * (lowSquared - lowSmooth1)
                    lowSmooth2 += envelopeCoefficient * (lowSmooth1 - lowSmooth2)
                }
                full[frame] = energy / Double(hopSize)
                fullEnvelope[frame] = fullSmooth2
                lowEnvelope[frame] = lowSmooth2
            }
        }

        count = frameCount
        duration = Double(monoCount) / rate
        hop = Double(hopSize) / rate
        edge = Self.movingAverage(full, window: 5).map(Self.decibels)
        level = Self.movingAverage(full, window: 40).map(Self.decibels)

        let fullDecibels = fullEnvelope.map(Self.decibels)
        let lowDecibels = lowEnvelope.map(Self.decibels)
        var onsets = [Double](repeating: 0, count: frameCount)
        for i in 1..<frameCount {
            let lowRise = max(-70, lowDecibels[i]) - max(-70, lowDecibels[i - 1])
            let fullRise = max(-70, fullDecibels[i]) - max(-70, fullDecibels[i - 1])
            // Kleine Schwankungen (< 0,5 dB je 10 ms) zählen nicht als Einsatz.
            onsets[i] = max(0, min(20, lowRise) - 0.5) + 0.5 * max(0, min(20, fullRise) - 0.5)
        }
        self.onsets = onsets
    }

    /// Typischer Pegel (80. Perzentil der Lautheit, ohne digitale Stille); `nil` bei reiner Stille.
    var loudness: Double? {
        let audible = level.filter { $0 > -70 }.sorted()
        guard audible.count >= 10 else { return nil }
        return audible[min(audible.count - 1, Int(Double(audible.count) * 0.8))]
    }

    /// Ab diesem Pegel gilt etwas als hörbar: 35 dB unter dem typischen Pegel, zwischen −65 und −45 dBFS.
    func audibleThreshold(loudness: Double) -> Double {
        min(max(loudness - 35, -65), -45)
    }

    static func decibels(_ energy: Double) -> Double {
        10 * log10(max(energy, 1e-12))
    }

    /// Zentrierter gleitender Mittelwert (über Präfixsummen, O(n)).
    static func movingAverage(_ values: [Double], window: Int) -> [Double] {
        let n = values.count
        guard window > 1, n > 0 else { return values }
        var prefix = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + values[i] }
        let half = window / 2
        var result = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let lower = max(0, i - half)
            let upper = min(n, i - half + window)
            result[i] = max(0, prefix[upper] - prefix[lower]) / Double(upper - lower)
        }
        return result
    }
}

// MARK: - Tempo und Schlaglage

enum BeatTracker {
    static let minimumBPM = 60.0
    static let maximumBPM = 200.0
    /// Mindestens so viel Musik braucht eine Tempo-Schätzung.
    static let minimumSeconds = 6.0
    /// Ausgleich für die Verzögerung der Hüllkurven (in Rasterschritten, an Testsignalen gemessen).
    static let onsetDelay = 0.0

    /// Schätzt Tempo und Schlaglage aus einer Einsatzkurve.
    /// - Parameters:
    ///   - startTime: Zeitpunkt des ersten Werts (Sekunden) – der Anker wird darauf bezogen.
    ///   - anchorAtEnd: Anker auf den letzten statt auf den ersten erkannten Schlag legen
    ///     (fürs Songende: dort wird das Raster gebraucht, kleine Tempofehler wachsen so nicht an).
    static func estimate(onsets: ArraySlice<Double>, hop: Double, startTime: Double, anchorAtEnd: Bool = false) -> BeatGrid? {
        let n = onsets.count
        guard Double(n) * hop >= minimumSeconds else { return nil }

        // Langsame Schwankungen entfernen, nur Anstiege behalten.
        let raw = Array(onsets)
        let trend = AnalysisFrames.movingAverage(raw, window: Int((1 / hop).rounded()))
        var pulses = [Double](repeating: 0, count: n)
        for i in 0..<n { pulses[i] = max(0, raw[i] - trend[i]) }
        let mean = pulses.reduce(0, +) / Double(n)
        guard mean > 1e-6 else { return nil }
        let centered = pulses.map { $0 - mean }

        let minLag = Int((60 / maximumBPM / hop).rounded(.down))
        let maxLag = Int((60 / minimumBPM / hop).rounded(.up))
        guard maxLag * 2 + 2 < n else { return nil }

        // Autokorrelation (normiert) für alle relevanten Abstände.
        var correlation = [Double](repeating: 0, count: 2 * maxLag + 3)
        let energy = centered.reduce(0) { $0 + $1 * $1 } / Double(n)
        guard energy > 0 else { return nil }
        centered.withUnsafeBufferPointer { values in
            for lag in max(1, minLag - 1)...(2 * maxLag + 2) {
                var sum = 0.0
                for i in 0..<(n - lag) { sum += values[i] * values[i + lag] }
                correlation[lag] = sum / Double(n - lag) / energy
            }
        }

        // Bewertung: eigene Periode + halbe Gewichtung der doppelten Periode, leicht bevorzugt um 120 BPM.
        func score(_ lag: Int) -> Double {
            let bpm = 60 / (Double(lag) * hop)
            let octave = log2(bpm / 120)
            let prior = exp(-0.5 * octave * octave)
            let doubled = 2 * lag < correlation.count ? correlation[2 * lag] : 0
            return prior * (correlation[lag] + 0.5 * doubled)
        }

        var bestLag = minLag
        var bestScore = -Double.infinity
        for lag in minLag...maxLag {
            let value = score(lag)
            if value > bestScore {
                bestScore = value
                bestLag = lag
            }
        }
        guard bestScore > 0 else { return nil }

        var period = Double(bestLag)
        if bestLag > minLag, bestLag < maxLag {
            let left = score(bestLag - 1)
            let right = score(bestLag + 1)
            let curvature = left - 2 * bestScore + right
            if curvature < 0 {
                period += min(0.5, max(-0.5, 0.5 * (left - right) / curvature))
            }
        }

        // Feinsuche: Kammfilter über Periode (±3 %) und Phase.
        let smooth = AnalysisFrames.movingAverage(pulses, window: 3)
        var best = (period: period, phase: 0.0, value: -1.0)
        var bestPhaseScores: [Double] = []
        smooth.withUnsafeBufferPointer { values in
            func sample(_ position: Double) -> Double {
                let index = Int(position)
                guard index >= 0, index + 1 < n else { return 0 }
                let fraction = position - Double(index)
                return values[index] * (1 - fraction) + values[index + 1] * fraction
            }
            for step in -30...30 {
                let candidate = period * (1 + Double(step) * 0.001)
                var phaseScores: [Double] = []
                phaseScores.reserveCapacity(Int(candidate * 2) + 1)
                var localBest = (phase: 0.0, value: -1.0)
                var phase = 0.0
                while phase < candidate {
                    var sum = 0.0
                    var count = 0
                    var position = phase
                    while position < Double(n - 1) {
                        sum += sample(position)
                        count += 1
                        position += candidate
                    }
                    let value = count > 0 ? sum / Double(count) : 0
                    phaseScores.append(value)
                    if value > localBest.value { localBest = (phase, value) }
                    phase += 0.5
                }
                if localBest.value > best.value {
                    best = (candidate, localBest.phase, localBest.value)
                    bestPhaseScores = phaseScores
                }
            }
        }
        guard best.value > 0, !bestPhaseScores.isEmpty else { return nil }

        // Sicherheit: deutlicher Puls (Autokorrelation) und eindeutige Phase (Kontrast im Kamm).
        let sortedPhases = bestPhaseScores.sorted()
        let median = sortedPhases[sortedPhases.count / 2]
        let contrast = max(0, (best.value - median) / best.value)
        let lagIndex = min(correlation.count - 1, max(1, Int(best.period.rounded())))
        let periodicity = max(0, correlation[lagIndex])

        // Genau: Regression über die tatsächlichen Einsatzspitzen in der Nähe jedes Schlags.
        var beatPeriod = best.period
        var firstBeat = best.phase
        var lastBeat = best.phase + (((Double(n - 1) - best.phase) / best.period).rounded(.down)) * best.period
        var regularity = 0.5
        if let fit = regression(pulses: pulses, period: best.period, phase: best.phase) {
            beatPeriod = fit.period
            firstBeat = fit.first
            lastBeat = fit.last
            // Streuung der Spitzen um das Raster: gleichmäßiger Puls ≈ 0, Rauschen ≈ 7 % der Periode.
            let spread = fit.deviation / fit.period
            regularity = exp(-pow(spread / 0.05, 2))
        }
        let confidence = min(1, max(0, contrast * min(1, periodicity / 0.25) * regularity))

        let bpm = 60 / (beatPeriod * hop)
        guard bpm.isFinite, bpm >= minimumBPM * 0.97, bpm <= maximumBPM * 1.03 else { return nil }
        let anchorFrame = (anchorAtEnd ? lastBeat : firstBeat) + onsetDelay
        return BeatGrid(
            bpm: (bpm * 100).rounded() / 100,
            anchor: TransitionAnalyzer.rounded(startTime + anchorFrame * hop),
            confidence: (confidence * 100).rounded() / 100
        )
    }

    /// Gewichtete lineare Regression der Einsatzspitzen über die Schlagnummer.
    /// Liefert Periode, Lage des ersten und letzten Schlags (Rasterschritte) und die Streuung.
    static func regression(pulses: [Double], period: Double, phase: Double) -> (period: Double, first: Double, last: Double, deviation: Double)? {
        let n = pulses.count
        guard n > 4, let strongest = pulses.max(), strongest > 0 else { return nil }
        let radius = max(2, period * 0.12)
        let threshold = strongest * 0.1
        var points: [(beat: Double, position: Double, weight: Double)] = []
        var beat = 0
        var predicted = phase
        while predicted < Double(n - 1) {
            let lower = max(1, Int((predicted - radius).rounded(.down)))
            let upper = min(n - 2, Int((predicted + radius).rounded(.up)))
            if lower <= upper {
                var peak = lower
                for i in lower...upper where pulses[i] > pulses[peak] { peak = i }
                let value = pulses[peak]
                if value > threshold {
                    var position = Double(peak)
                    let left = pulses[peak - 1]
                    let right = pulses[peak + 1]
                    let curvature = left - 2 * value + right
                    if curvature < 0 {
                        position += min(0.5, max(-0.5, 0.5 * (left - right) / curvature))
                    }
                    points.append((Double(beat), position, value))
                }
            }
            beat += 1
            predicted += period
        }
        guard points.count >= 6 else { return nil }

        var sumW = 0.0, sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumXY = 0.0
        for point in points {
            sumW += point.weight
            sumX += point.weight * point.beat
            sumY += point.weight * point.position
            sumXX += point.weight * point.beat * point.beat
            sumXY += point.weight * point.beat * point.position
        }
        let denominator = sumW * sumXX - sumX * sumX
        guard abs(denominator) > 1e-9 else { return nil }
        let slope = (sumW * sumXY - sumX * sumY) / denominator
        let intercept = (sumY - slope * sumX) / sumW
        guard slope > 0, abs(slope / period - 1) < 0.03 else { return nil }

        var squared = 0.0
        for point in points {
            let residual = point.position - (intercept + slope * point.beat)
            squared += point.weight * residual * residual
        }
        let deviation = (squared / sumW).squareRoot()
        let lastIndex = ((Double(n - 1) - intercept) / slope).rounded(.down)
        return (slope, intercept, intercept + lastIndex * slope, deviation)
    }
}
