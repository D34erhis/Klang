import XCTest
@testable import KlangCore

// MARK: - Synthetische Testsignale

/// Deterministische Testmusik: Bassdrum, Snare, Hi-Hat, Flächenklang und Rauschen.
private struct TestSignal {
    let sampleRate: Double
    var samples: [Float]
    private var seed: UInt64 = 0x9E37_79B9_7F4A_7C15

    init(seconds: Double, sampleRate: Double = 22_050) {
        self.sampleRate = sampleRate
        samples = [Float](repeating: 0, count: Int(seconds * sampleRate))
    }

    private mutating func noise() -> Float {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(Double(seed >> 11) / Double(UInt64(1) << 53) * 2 - 1)
    }

    private func index(_ time: Double) -> Int {
        min(samples.count, max(0, Int((time * sampleRate).rounded())))
    }

    private mutating func addBurst(at time: Double, length: Double, decay: Double, amplitude: Float, tone: Double?) {
        let start = index(time)
        let count = Int(length * sampleRate)
        for k in 0..<count where start + k < samples.count {
            let t = Double(k) / sampleRate
            let envelope = Float(exp(-t / decay))
            let value: Float
            if let tone {
                value = Float(sin(2 * .pi * tone * t))
            } else {
                value = noise()
            }
            samples[start + k] += amplitude * envelope * value
        }
    }

    /// Schlagzeug: Bassdrum auf jedem Schlag, Snare auf 2 und 4, Hi-Hat auf Achteln.
    /// `jitter` verschiebt jeden Schlag zufällig um bis zu so viele Sekunden (menschliches Timing).
    mutating func addGroove(bpm: Double, from: Double, to: Double, offset: Double, jitter: Double = 0) {
        let period = 60 / bpm
        var beat = 0
        var time = offset
        while time < to {
            if time >= from {
                let hit = max(0, time + jitter * Double(noise()))
                addBurst(at: hit, length: 0.25, decay: 0.07, amplitude: 0.8, tone: 60)
                addBurst(at: hit, length: 0.006, decay: 0.002, amplitude: 0.3, tone: nil)
                if beat % 2 == 1 {
                    addBurst(at: hit, length: 0.18, decay: 0.05, amplitude: 0.35, tone: nil)
                }
                addBurst(at: hit, length: 0.03, decay: 0.008, amplitude: 0.12, tone: nil)
                if time + period / 2 < to {
                    addBurst(at: time + period / 2 + jitter * Double(noise()), length: 0.03, decay: 0.008, amplitude: 0.12, tone: nil)
                }
            }
            beat += 1
            time += period
        }
    }

    /// Gehaltener Akkord (Flächenklang).
    mutating func addPad(from: Double, to: Double, amplitude: Float = 0.05) {
        for i in index(from)..<index(to) {
            let t = Double(i) / sampleRate
            let chord = sin(2 * .pi * 220 * t) + sin(2 * .pi * 277.18 * t) + sin(2 * .pi * 329.63 * t)
            samples[i] += amplitude * Float(chord)
        }
    }

    mutating func addNoise(from: Double, to: Double, amplitude: Float) {
        for i in index(from)..<index(to) {
            samples[i] += amplitude * noise()
        }
    }

    mutating func addMusic(bpm: Double, from: Double, to: Double, offset: Double) {
        addGroove(bpm: bpm, from: from, to: to, offset: offset)
        addPad(from: from, to: to)
        addNoise(from: from, to: to, amplitude: 0.003)
    }

    /// Lineare Lautstärkerampe (Amplitude) zwischen zwei Zeitpunkten.
    mutating func fade(from: Double, to: Double, startGain: Float, endGain: Float) {
        let start = index(from)
        let end = index(to)
        guard end > start else { return }
        for i in start..<end {
            let x = Float(i - start) / Float(end - start)
            samples[i] *= startGain + (endGain - startGain) * x
        }
    }

    mutating func silence(from: Double, to: Double) {
        for i in index(from)..<index(to) { samples[i] = 0 }
    }
}

// MARK: - Analyse

final class TransitionAnalyzerTests: XCTestCase {
    func testHeadSkipsLeadingSilence() throws {
        var signal = TestSignal(seconds: 24)
        signal.addMusic(bpm: 120, from: 2, to: 24, offset: 2)
        let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
        XCTAssertEqual(head.audibleStart, 2, accuracy: 0.06)
        XCTAssertLessThan(head.introLength, 1)
        XCTAssertEqual(head.analyzedDuration, 24, accuracy: 0.02)
    }

    func testHeadMeasuresFadeIn() throws {
        var signal = TestSignal(seconds: 24)
        signal.addMusic(bpm: 120, from: 1, to: 24, offset: 1)
        signal.fade(from: 1, to: 7, startGain: 0, endGain: 1)
        let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
        XCTAssertEqual(head.audibleStart, 1, accuracy: 0.3)
        // −6 dB entspricht der halben Amplitude: nach der Hälfte des Einblendens.
        XCTAssertEqual(head.fullLevelStart, 4, accuracy: 0.8)
        XCTAssertGreaterThanOrEqual(head.introLength, 2)
    }

    func testTailDetectsFadeOutAndSilence() throws {
        var signal = TestSignal(seconds: 42)
        signal.addMusic(bpm: 124, from: 0, to: 40, offset: 0.1)
        signal.fade(from: 30, to: 40, startGain: 1, endGain: 0)
        let tail = try XCTUnwrap(TransitionAnalyzer.analyzeTail(samples: signal.samples, sampleRate: signal.sampleRate))
        XCTAssertTrue(tail.isFadeOut)
        XCTAssertEqual(tail.silenceBeforeEnd, 2.2, accuracy: 0.35)
        XCTAssertEqual(tail.fullLevelBeforeEnd, 7, accuracy: 0.9)
        XCTAssertGreaterThan(tail.decayLength, 2.5)
    }

    func testTailDetectsHardEnding() throws {
        var signal = TestSignal(seconds: 30.6)
        signal.addMusic(bpm: 120, from: 0, to: 30, offset: 0)
        signal.silence(from: 30, to: 30.6)
        let tail = try XCTUnwrap(TransitionAnalyzer.analyzeTail(samples: signal.samples, sampleRate: signal.sampleRate))
        XCTAssertFalse(tail.isFadeOut)
        XCTAssertEqual(tail.silenceBeforeEnd, 0.6, accuracy: 0.15)
    }

    func testTempoAndBeatPosition() throws {
        for (bpm, offset) in [(120.0, 0.25), (100.0, 0.37), (128.0, 0.05), (90.0, 0.4), (140.0, 0.2)] {
            var signal = TestSignal(seconds: 24)
            signal.addMusic(bpm: bpm, from: 0, to: 24, offset: offset)
            let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
            let beat = try XCTUnwrap(head.beat, "kein Tempo bei \(bpm) BPM")
            XCTAssertEqual(beat.bpm, bpm, accuracy: bpm * 0.005, "Tempo bei \(bpm) BPM")
            XCTAssertGreaterThan(beat.confidence, 0.5, "Sicherheit bei \(bpm) BPM")
            let error = remainder(beat.anchor - offset, 60 / bpm)
            XCTAssertLessThan(abs(error), 0.02, "Schlaglage bei \(bpm) BPM")
        }
    }

    func testTempoWithHumanTiming() throws {
        var signal = TestSignal(seconds: 30)
        signal.addGroove(bpm: 96, from: 0, to: 30, offset: 0.1, jitter: 0.012)
        signal.addPad(from: 0, to: 30)
        let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
        let beat = try XCTUnwrap(head.beat)
        XCTAssertEqual(beat.bpm, 96, accuracy: 0.3)
        XCTAssertGreaterThan(beat.confidence, TransitionPlanner.beatConfidence)
        XCTAssertLessThan(abs(remainder(beat.anchor - 0.1, 60 / 96)), 0.02)
    }

    func testTempoAtCDSampleRate() throws {
        var signal = TestSignal(seconds: 20, sampleRate: 44_100)
        signal.addMusic(bpm: 118, from: 0, to: 20, offset: 0.3)
        let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
        let beat = try XCTUnwrap(head.beat)
        XCTAssertEqual(beat.bpm, 118, accuracy: 0.6)
        XCTAssertLessThan(abs(remainder(beat.anchor - 0.3, 60 / 118)), 0.02)
    }

    func testTailBeatIsMeasuredFromTheEnd() throws {
        var signal = TestSignal(seconds: 40)
        signal.addMusic(bpm: 110, from: 0, to: 40, offset: 0.15)
        let tail = try XCTUnwrap(TransitionAnalyzer.analyzeTail(samples: signal.samples, sampleRate: signal.sampleRate))
        let beat = try XCTUnwrap(tail.beat)
        XCTAssertEqual(beat.bpm, 110, accuracy: 0.6)
        // Anker in „Sekunden vor dem Ende“ → zurückgerechnet muss er auf einem Schlag liegen.
        let absolute = beat.fromEnd(duration: tail.analyzedDuration)
        XCTAssertLessThan(abs(remainder(absolute.anchor - 0.15, 60 / 110)), 0.02)
    }

    func testNoiseHasNoConfidentBeat() throws {
        var signal = TestSignal(seconds: 20)
        signal.addNoise(from: 0, to: 20, amplitude: 0.3)
        let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
        if let beat = head.beat {
            XCTAssertLessThan(beat.confidence, TransitionPlanner.beatConfidence)
        }
    }

    func testSustainedToneHasNoBeat() throws {
        var signal = TestSignal(seconds: 20)
        signal.addPad(from: 0, to: 20, amplitude: 0.2)
        let head = try XCTUnwrap(TransitionAnalyzer.analyzeHead(samples: signal.samples, sampleRate: signal.sampleRate))
        if let beat = head.beat {
            XCTAssertLessThan(beat.confidence, TransitionPlanner.beatConfidence)
        }
        XCTAssertEqual(head.audibleStart, 0, accuracy: 0.03)
    }

    func testSilenceAndTinyInputsYieldNoProfile() {
        XCTAssertNil(TransitionAnalyzer.analyzeHead(samples: [Float](repeating: 0, count: 22_050 * 5), sampleRate: 22_050))
        XCTAssertNil(TransitionAnalyzer.analyzeTail(samples: [0.1, -0.1], sampleRate: 22_050))
        XCTAssertNil(TransitionAnalyzer.analyzeHead(samples: [], sampleRate: 44_100))
    }

    func testProfileRoundTrip() throws {
        let profile = TransitionProfile(
            head: TransitionHead(audibleStart: 0.4, fullLevelStart: 2, loudness: -12, beat: BeatGrid(bpm: 120, anchor: 0.5, confidence: 0.8), analyzedDuration: 30),
            tail: TransitionTail(silenceBeforeEnd: 1, fullLevelBeforeEnd: 9, isFadeOut: true, loudness: -13, beat: nil, analyzedDuration: 45)
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(TransitionProfile.self, from: data)
        XCTAssertEqual(decoded, profile)
        XCTAssertTrue(decoded.isCurrent)
    }
}

// MARK: - Planung

final class TransitionPlannerTests: XCTestCase {
    private func tail(silence: Double = 0, fullLevel: Double? = nil, fade: Bool = false, loudness: Double = -14, beat: BeatGrid? = nil) -> TransitionTail {
        TransitionTail(silenceBeforeEnd: silence, fullLevelBeforeEnd: fullLevel ?? silence, isFadeOut: fade, loudness: loudness, beat: beat, analyzedDuration: 45)
    }

    private func head(start: Double = 0, fullLevel: Double? = nil, loudness: Double = -14, beat: BeatGrid? = nil) -> TransitionHead {
        TransitionHead(audibleStart: start, fullLevelStart: fullLevel ?? start, loudness: loudness, beat: beat, analyzedDuration: 30)
    }

    func testOffMeansNoPlan() {
        let input = TransitionPlanner.Input(mode: .off, outgoingDuration: 200, incomingDuration: 180, tail: tail(), head: head())
        XCTAssertNil(TransitionPlanner.plan(input))
    }

    func testCrossfadeUsesFixedDurationAndTrimsSilence() throws {
        let input = TransitionPlanner.Input(mode: .crossfade, crossfadeDuration: 6, outgoingDuration: 200, incomingDuration: 180, tail: tail(silence: 1.5), head: head(start: 0.8))
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertEqual(plan.style, .crossfade)
        XCTAssertEqual(plan.startTime, 192.5, accuracy: 0.001)
        XCTAssertEqual(plan.duration, 6, accuracy: 0.001)
        XCTAssertEqual(plan.incomingStart, 0.8, accuracy: 0.001)
        XCTAssertEqual(plan.incomingRate, 1)
        XCTAssertEqual(plan.incomingGain, 1)
    }

    func testCrossfadeDurationIsClamped() throws {
        let long = try XCTUnwrap(TransitionPlanner.plan(.init(mode: .crossfade, crossfadeDuration: 30, outgoingDuration: 200, incomingDuration: 200, tail: nil, head: nil)))
        XCTAssertEqual(long.duration, 12, accuracy: 0.001)
        let short = try XCTUnwrap(TransitionPlanner.plan(.init(mode: .crossfade, crossfadeDuration: 0.2, outgoingDuration: 200, incomingDuration: 200, tail: nil, head: nil)))
        XCTAssertEqual(short.duration, 1, accuracy: 0.001)
        XCTAssertEqual(short.startTime, 199, accuracy: 0.001)
    }

    func testAutoMixBlendsIntoFadeOut() throws {
        let input = TransitionPlanner.Input(mode: .automix, outgoingDuration: 240, incomingDuration: 200, tail: tail(silence: 2, fullLevel: 12, fade: true), head: head(start: 0.5, fullLevel: 0.6))
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertEqual(plan.style, .blend)
        XCTAssertEqual(plan.duration, 4.5, accuracy: 0.001)
        XCTAssertEqual(plan.startTime, 233.5, accuracy: 0.001)
        XCTAssertEqual(plan.incomingStart, 0.5, accuracy: 0.001)
        XCTAssertTrue(plan.fadesInIncoming)
    }

    func testAutoMixLetsSoftIntroRunUnderFadeOut() throws {
        let input = TransitionPlanner.Input(mode: .automix, outgoingDuration: 240, incomingDuration: 200, tail: tail(silence: 2, fullLevel: 12, fade: true), head: head(start: 0, fullLevel: 6))
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertEqual(plan.style, .blend)
        XCTAssertEqual(plan.duration, 6, accuracy: 0.001)
        XCTAssertEqual(plan.startTime, 232, accuracy: 0.001)
        XCTAssertFalse(plan.fadesInIncoming)
    }

    func testAutoMixJoinsHardEndingsSeamlessly() throws {
        let input = TransitionPlanner.Input(mode: .automix, outgoingDuration: 240, incomingDuration: 200, tail: tail(silence: 0.8), head: head(start: 0.3))
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertEqual(plan.style, .cut)
        XCTAssertEqual(plan.startTime, 238.85, accuracy: 0.001)
        XCTAssertEqual(plan.duration, 0.35, accuracy: 0.001)
        XCTAssertEqual(plan.incomingStart, 0.3, accuracy: 0.001)
        XCTAssertFalse(plan.isBeatMatched)
    }

    func testAutoMixOverlaysSoftIntroOnHardEnding() throws {
        let input = TransitionPlanner.Input(mode: .automix, outgoingDuration: 240, incomingDuration: 200, tail: tail(silence: 0.5), head: head(start: 0, fullLevel: 8))
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertEqual(plan.style, .overlay)
        XCTAssertEqual(plan.duration, 4, accuracy: 0.001)
        XCTAssertEqual(plan.startTime, 235.5, accuracy: 0.001)
        XCTAssertFalse(plan.fadesInIncoming)
    }

    func testAutoMixWithoutAnalysisUsesGentleCrossfade() throws {
        let plan = try XCTUnwrap(TransitionPlanner.plan(.init(mode: .automix, outgoingDuration: 240, incomingDuration: nil, tail: nil, head: nil)))
        XCTAssertEqual(plan.style, .crossfade)
        XCTAssertEqual(plan.startTime, 236, accuracy: 0.001)
        XCTAssertEqual(plan.duration, 4, accuracy: 0.001)
    }

    func testBeatMatchingAlignsBeatsAndAdjustsTempo() throws {
        let outgoingBeat = BeatGrid(bpm: 120, anchor: 0.3, confidence: 0.9)
        let incomingBeat = BeatGrid(bpm: 123, anchor: 0.25, confidence: 0.8)
        let input = TransitionPlanner.Input(
            mode: .automix,
            outgoingDuration: 200,
            incomingDuration: 210,
            tail: tail(silence: 1, fullLevel: 11, fade: true, beat: outgoingBeat),
            head: head(start: 0.2, fullLevel: 0.25, beat: incomingBeat)
        )
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertTrue(plan.isBeatMatched)
        XCTAssertEqual(plan.incomingRate, 120 / 123, accuracy: 0.0001)
        // Erster Schlag von B (0,25 s) muss auf einen Schlag von A fallen (Raster ab 199,7 s, alle 0,5 s).
        let firstIncomingBeat = plan.startTime + (0.25 - plan.incomingStart) / plan.incomingRate
        XCTAssertLessThan(abs(remainder(firstIncomingBeat - 199.7, 0.5)), 0.002)
        // Der Übergang endet weiterhin mit dem hörbaren Ende von A.
        XCTAssertEqual(plan.endTime, 199, accuracy: 0.002)
        XCTAssertLessThan(abs(plan.startTime - 194.5), 0.26)
    }

    func testBeatMatchingFoldsHalfAndDoubleTempo() throws {
        let half = try XCTUnwrap(TransitionPlanner.matchingRate(outgoingBPM: 120, incomingBPM: 61))
        XCTAssertEqual(half, 120 / 122, accuracy: 0.0001)
        let double = try XCTUnwrap(TransitionPlanner.matchingRate(outgoingBPM: 87, incomingBPM: 172))
        XCTAssertEqual(double, 87 / 86, accuracy: 0.0001)
        XCTAssertEqual(TransitionPlanner.matchingRate(outgoingBPM: 120, incomingBPM: 120.3), 1)
    }

    func testDistantTempiAreNotMatched() throws {
        XCTAssertNil(TransitionPlanner.matchingRate(outgoingBPM: 120, incomingBPM: 135))
        let input = TransitionPlanner.Input(
            mode: .automix,
            outgoingDuration: 200,
            incomingDuration: 210,
            tail: tail(silence: 1, fullLevel: 11, fade: true, beat: BeatGrid(bpm: 120, anchor: 0.3, confidence: 0.9)),
            head: head(start: 0.2, beat: BeatGrid(bpm: 135, anchor: 0.2, confidence: 0.9))
        )
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertFalse(plan.isBeatMatched)
        XCTAssertEqual(plan.incomingRate, 1)
    }

    func testUncertainBeatsAreNotMatched() throws {
        let input = TransitionPlanner.Input(
            mode: .automix,
            outgoingDuration: 200,
            incomingDuration: 210,
            tail: tail(silence: 1, fullLevel: 11, fade: true, beat: BeatGrid(bpm: 120, anchor: 0.3, confidence: 0.2)),
            head: head(start: 0.2, beat: BeatGrid(bpm: 121, anchor: 0.2, confidence: 0.9))
        )
        let plan = try XCTUnwrap(TransitionPlanner.plan(input))
        XCTAssertFalse(plan.isBeatMatched)
    }

    func testLevelMatching() {
        XCTAssertEqual(TransitionPlanner.levelMatchGain(outgoing: -14, incoming: -10), 0.631, accuracy: 0.001)
        XCTAssertEqual(TransitionPlanner.levelMatchGain(outgoing: -14, incoming: -2), 0.5)
        XCTAssertEqual(TransitionPlanner.levelMatchGain(outgoing: -10, incoming: -14), 1)
        XCTAssertEqual(TransitionPlanner.levelMatchGain(outgoing: -14, incoming: -13.5), 1)
        XCTAssertEqual(TransitionPlanner.levelMatchGain(outgoing: nil, incoming: -10), 1)

        let input = TransitionPlanner.Input(mode: .automix, outgoingDuration: 200, incomingDuration: 200, tail: tail(silence: 1, loudness: -16), head: head(loudness: -10))
        let plan = TransitionPlanner.plan(input)
        XCTAssertEqual(plan?.incomingGain ?? 0, 0.501, accuracy: 0.002)
    }

    func testShortTracksAreNotBlended() {
        XCTAssertNil(TransitionPlanner.plan(.init(mode: .automix, outgoingDuration: 20, incomingDuration: 200, tail: nil, head: nil)))
        XCTAssertNil(TransitionPlanner.plan(.init(mode: .crossfade, outgoingDuration: 200, incomingDuration: 12, tail: nil, head: nil)))
        XCTAssertNil(TransitionPlanner.plan(.init(mode: .crossfade, outgoingDuration: .nan, incomingDuration: 200, tail: nil, head: nil)))
    }

    func testTransitionNeverCutsTooMuch() throws {
        // 25 s Stille am Ende eines 60-s-Titels: höchstens die zweite Hälfte wird angetastet.
        let plan = try XCTUnwrap(TransitionPlanner.plan(.init(mode: .crossfade, crossfadeDuration: 12, outgoingDuration: 60, incomingDuration: 200, tail: tail(silence: 25), head: nil)))
        XCTAssertEqual(plan.startTime, 30, accuracy: 0.001)
        XCTAssertEqual(plan.duration, 5, accuracy: 0.001)
        // Lange Stille am Anfang von B wird höchstens 12 s übersprungen.
        let skip = try XCTUnwrap(TransitionPlanner.plan(.init(mode: .crossfade, outgoingDuration: 200, incomingDuration: 200, tail: nil, head: head(start: 40))))
        XCTAssertEqual(skip.incomingStart, 12, accuracy: 0.001)
    }

    func testAlbumSequencesStayGapless() {
        var first = Track(source: .jamendo, sourceID: "1", title: "Eins", artistName: "Band", albumTitle: "Album", albumID: "jamendo:album:7", duration: 200, trackNumber: 3)
        var second = Track(source: .jamendo, sourceID: "2", title: "Zwei", artistName: "Band", albumTitle: "Album", albumID: "jamendo:album:7", duration: 200, trackNumber: 4)
        XCTAssertFalse(TransitionPlanner.allowsTransition(from: first, to: second))
        XCTAssertTrue(TransitionPlanner.allowsTransition(from: second, to: first))

        second.albumID = "jamendo:album:8"
        XCTAssertTrue(TransitionPlanner.allowsTransition(from: first, to: second))

        // Lokale Titel ohne Album-ID: Albumtitel und Interpret entscheiden.
        first.albumID = nil
        second.albumID = nil
        XCTAssertFalse(TransitionPlanner.allowsTransition(from: first, to: second))

        second.duration = 20
        second.trackNumber = 9
        XCTAssertFalse(TransitionPlanner.allowsTransition(from: first, to: second))
    }

    func testGainCurves() {
        let crossfade = TransitionPlan(style: .crossfade, startTime: 0, duration: 6, incomingStart: 0)
        for x in stride(from: 0.0, through: 1.0, by: 0.1) {
            let gains = crossfade.gains(at: x)
            XCTAssertEqual(gains.outgoing * gains.outgoing + gains.incoming * gains.incoming, 1, accuracy: 1e-9)
        }
        XCTAssertEqual(crossfade.gains(at: 0).outgoing, 1, accuracy: 1e-9)
        XCTAssertEqual(crossfade.gains(at: 1).incoming, 1, accuracy: 1e-9)

        let blend = TransitionPlan(style: .blend, startTime: 0, duration: 6, incomingStart: 0, fadesInIncoming: false)
        XCTAssertGreaterThan(blend.gains(at: 0.5).outgoing, 0.9)
        XCTAssertEqual(blend.gains(at: 0.1).incoming, 1, accuracy: 1e-9)
        XCTAssertEqual(blend.gains(at: 1).outgoing, 0, accuracy: 1e-9)

        let overlay = TransitionPlan(style: .overlay, startTime: 0, duration: 4, incomingStart: 0, fadesInIncoming: false)
        XCTAssertEqual(overlay.gains(at: 0.8).outgoing, 1, accuracy: 1e-9)
        XCTAssertEqual(overlay.gains(at: 1).outgoing, 0, accuracy: 1e-9)
        XCTAssertEqual(overlay.gains(at: 0).incoming, 0, accuracy: 1e-9)
        XCTAssertEqual(overlay.gains(at: 0.05).incoming, 1, accuracy: 1e-9)
    }

    func testBeatGridHelpers() {
        let grid = BeatGrid(bpm: 120, anchor: 0.3, confidence: 1)
        XCTAssertEqual(grid.nextBeat(atOrAfter: 0.3), 0.3, accuracy: 1e-9)
        XCTAssertEqual(grid.nextBeat(atOrAfter: 0.31), 0.8, accuracy: 1e-9)
        XCTAssertEqual(grid.nextBeat(atOrAfter: -0.5), -0.2, accuracy: 1e-9)
        XCTAssertEqual(grid.nearestBeat(to: 10.04), 9.8, accuracy: 1e-9)
        XCTAssertEqual(grid.fromEnd(duration: 100).anchor, 99.7, accuracy: 1e-9)
    }
}

// MARK: - MP3-Rahmen

final class MPEGAudioScannerTests: XCTestCase {
    /// MPEG-1 Layer III, 128 kbit/s, 44,1 kHz → 417 Bytes je Rahmen.
    private func frame() -> [UInt8] {
        [0xFF, 0xFB, 0x90, 0x00] + [UInt8](repeating: 0, count: 413)
    }

    func testFrameHeaderParsing() throws {
        let header = try XCTUnwrap(MPEGAudioScanner.FrameHeader(bytes: frame(), at: 0))
        XCTAssertEqual(header.version, 1)
        XCTAssertEqual(header.layer, 3)
        XCTAssertEqual(header.bitrate, 128_000)
        XCTAssertEqual(header.sampleRate, 44_100)
        XCTAssertEqual(header.length, 417)
        XCTAssertNil(MPEGAudioScanner.FrameHeader(bytes: [0xFF, 0xFB, 0xF0, 0x00], at: 0)) // Bitrate-Index 15
        XCTAssertNil(MPEGAudioScanner.FrameHeader(bytes: [0xFF, 0xF9, 0x90, 0x00], at: 0)) // Layer reserviert
    }

    func testFindsFrameChainAfterJunk() throws {
        var junk = [UInt8](repeating: 0x55, count: 100)
        junk.replaceSubrange(10..<14, with: [0xFF, 0xFB, 0x90, 0x00]) // falscher Rahmenanfang
        let data = Data(junk + frame() + frame() + frame() + frame())
        XCTAssertEqual(MPEGAudioScanner.firstFrameOffset(in: data), 100)
    }

    func testShortChainAtEndOfData() {
        let data = Data([UInt8](repeating: 0x11, count: 7) + frame() + frame())
        XCTAssertEqual(MPEGAudioScanner.firstFrameOffset(in: data), 7)
        XCTAssertNil(MPEGAudioScanner.firstFrameOffset(in: Data([UInt8](repeating: 0x11, count: 500))))
    }

    func testID3TagSize() {
        var tag: [UInt8] = [0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 2, 1]
        XCTAssertEqual(MPEGAudioScanner.id3TagSize(Data(tag)), 10 + 257)
        tag[5] = 0x10 // Fußzeile
        XCTAssertEqual(MPEGAudioScanner.id3TagSize(Data(tag)), 10 + 257 + 10)
        XCTAssertEqual(MPEGAudioScanner.id3TagSize(Data(frame())), 0)
    }
}
