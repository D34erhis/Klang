import AVFoundation
import KlangCore

/// Liefert Übergangsprofile (Songanfang und -ende) für AutoMix und Überblenden.
///
/// * **Lokale Dateien** (Import, Downloads) werden direkt gelesen: die ersten 30 und die letzten 45 Sekunden.
/// * **Streams**: Es werden nur Ausschnitte per HTTP-Range geladen – der Anfang bzw. das Ende der
///   MP3-Datei (im WLAN bis ca. 1 MB, über Mobilfunk etwa die Hälfte, im Datensparmodus gar nichts).
/// * Ergebnisse liegen im Speicher und als kleine JSON-Dateien im Cache-Ordner, damit jeder Titel
///   nur einmal analysiert wird.
///
/// Datenschutz: Abgerufen werden ausschließlich die öffentlichen Audio-Adressen der freien Quellen –
/// ohne Cookies, ohne Kennungen, nur mit dem allgemeinen User-Agent der App.
actor TransitionProfileStore {
    static let shared = TransitionProfileStore()

    enum Part: String, Sendable {
        case head
        case tail
    }

    /// Woher die Audiodaten für die Analyse kommen.
    enum Source: Sendable {
        case file(URL)
        case remote(URL, budget: RemoteBudget)
        case unavailable
    }

    /// Wie viele Bytes eines Streams für die Analyse geladen werden dürfen.
    struct RemoteBudget: Sendable {
        var headBytes: Int
        var tailBytes: Int

        static let wifi = RemoteBudget(headBytes: 640 * 1024, tailBytes: 960 * 1024)
        static let cellular = RemoteBudget(headBytes: 320 * 1024, tailBytes: 480 * 1024)
    }

    private struct DecodedAudio {
        var samples: [Float]
        var sampleRate: Double
    }

    private var memory: [String: TransitionProfile] = [:]
    private var running: [String: Task<TransitionProfile?, Never>] = [:]
    /// In dieser Sitzung gescheiterte Analysen – werden nicht ständig wiederholt.
    private var failed: Set<String> = []
    private let directory: URL
    private let session: URLSession

    init() {
        directory = FileLocations.ensure(FileLocations.caches.appendingPathComponent("Transitions", isDirectory: true))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 45
        configuration.httpAdditionalHeaders = ["User-Agent": HTTPClient.defaultUserAgent]
        configuration.allowsConstrainedNetworkAccess = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    // MARK: - Abfrage

    /// Liefert das Profil mit dem gewünschten Teil – aus dem Cache oder per Analyse.
    /// `nil`, wenn nichts bekannt ist und die Analyse nicht möglich war.
    func profile(for trackID: String, part: Part, source: Source) async -> TransitionProfile? {
        if let cached = cachedProfile(for: trackID), cached.contains(part) {
            return cached
        }
        let key = trackID + "#" + part.rawValue
        if let task = running[key] {
            return await task.value
        }
        if failed.contains(key) {
            return memory[trackID]
        }
        if case .unavailable = source {
            return memory[trackID]
        }

        let session = self.session
        let task = Task<TransitionProfile?, Never> {
            let analyzed = await Task.detached(priority: .utility) {
                await Self.analyze(part: part, source: source, session: session)
            }.value
            return self.store(analyzed, part: part, trackID: trackID, key: key)
        }
        running[key] = task
        return await task.value
    }

    /// Bereits bekanntes Profil (Speicher oder Cache-Datei), ohne neue Analyse.
    func cachedProfile(for trackID: String) -> TransitionProfile? {
        if let profile = memory[trackID] {
            return profile
        }
        guard let data = try? Data(contentsOf: fileURL(for: trackID)),
              let profile = try? JSONDecoder().decode(TransitionProfile.self, from: data),
              profile.isCurrent else { return nil }
        memory[trackID] = profile
        return profile
    }

    /// Leert den Profil-Cache (Speicher und Dateien).
    func clearCache() {
        memory.removeAll()
        failed.removeAll()
        try? FileManager.default.removeItem(at: directory)
        FileLocations.ensure(directory)
    }

    private func store(_ analyzed: TransitionProfile?, part: Part, trackID: String, key: String) -> TransitionProfile? {
        running[key] = nil
        guard let analyzed else {
            failed.insert(key)
            return memory[trackID]
        }
        var profile = memory[trackID] ?? TransitionProfile()
        switch part {
        case .head: profile.head = analyzed.head
        case .tail: profile.tail = analyzed.tail
        }
        memory[trackID] = profile
        if let data = try? JSONEncoder().encode(profile) {
            try? data.write(to: fileURL(for: trackID), options: [.atomic])
        }
        return profile
    }

    private func fileURL(for trackID: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let name = String(trackID.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return directory.appendingPathComponent(name).appendingPathExtension("json")
    }

    // MARK: - Analyse (außerhalb des Actors)

    private static func analyze(part: Part, source: Source, session: URLSession) async -> TransitionProfile? {
        let audio: DecodedAudio?
        switch source {
        case .unavailable:
            return nil
        case .file(let url):
            audio = readFile(url, part: part)
        case .remote(let url, let budget):
            audio = await fetchAndDecode(url, part: part, budget: budget, session: session)
        }
        guard let audio, !audio.samples.isEmpty else { return nil }
        switch part {
        case .head:
            return TransitionAnalyzer.analyzeHead(samples: audio.samples, sampleRate: audio.sampleRate)
                .map { TransitionProfile(head: $0) }
        case .tail:
            return TransitionAnalyzer.analyzeTail(samples: audio.samples, sampleRate: audio.sampleRate)
                .map { TransitionProfile(tail: $0) }
        }
    }

    /// Liest Anfang oder Ende einer lokalen Audiodatei als Mono-Samples.
    private static func readFile(_ url: URL, part: Part) -> DecodedAudio? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return nil }
        let total = file.length
        switch part {
        case .head:
            let wanted = AVAudioFramePosition(TransitionAnalyzer.headSeconds * sampleRate)
            file.framePosition = 0
            return readMono(file, frames: min(wanted, total))
        case .tail:
            let wanted = AVAudioFramePosition(TransitionAnalyzer.tailSeconds * sampleRate)
            let start = max(0, total - wanted)
            file.framePosition = start
            return readMono(file, frames: total - start)
        }
    }

    /// Liest bis zu `frames` Frames und mischt alle Kanäle zu Mono.
    private static func readMono(_ file: AVAudioFile, frames: AVAudioFramePosition) -> DecodedAudio? {
        let format = file.processingFormat
        let chunk: AVAudioFrameCount = 32_768
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        let channels = Int(format.channelCount)
        guard channels > 0 else { return nil }
        var samples: [Float] = []
        let expected = file.length > 0 ? min(frames, file.length + AVAudioFramePosition(chunk)) : frames
        samples.reserveCapacity(Int(min(expected, 3_000_000)))
        var remaining = frames
        while remaining > 0 {
            let count = AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining))
            do {
                try file.read(into: buffer, frameCount: count)
            } catch {
                break // abgeschnittene Ausschnitte enden oft mitten in einem Rahmen
            }
            let read = Int(buffer.frameLength)
            guard read > 0, let data = buffer.floatChannelData else { break }
            let scale = 1 / Float(channels)
            for frame in 0..<read {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += data[channel][frame]
                }
                samples.append(sum * scale)
            }
            remaining -= AVAudioFramePosition(read)
        }
        return samples.isEmpty ? nil : DecodedAudio(samples: samples, sampleRate: format.sampleRate)
    }

    /// Lädt einen Ausschnitt des Streams und dekodiert ihn.
    private static func fetchAndDecode(_ url: URL, part: Part, budget: RemoteBudget, session: URLSession) async -> DecodedAudio? {
        do {
            switch part {
            case .head:
                let snippet = try await fetchHead(url, bytes: budget.headBytes, session: session)
                if let audio = decodeMPEGSnippet(snippet) {
                    return audio
                }
                // Kein MP3: FLAC, WAV & Co. lassen sich oft auch als abgeschnittener Anfang lesen.
                let fileExtension = DownloadSessionDelegate.fileExtension(mimeType: nil, url: url)
                guard fileExtension != "mp3" else { return nil }
                return decodeSnippet(snippet, fileExtension: fileExtension)
            case .tail:
                // Ein Ausschnitt vom Dateiende lässt sich nur bei MP3 sauber dekodieren.
                let snippet = try await fetchTail(url, bytes: budget.tailBytes, session: session)
                return decodeMPEGSnippet(snippet)
            }
        } catch {
            return nil
        }
    }

    /// Anfang der Datei – ein großes ID3-Tag (eingebettetes Cover) wird übersprungen.
    private static func fetchHead(_ url: URL, bytes: Int, session: URLSession) async throws -> Data {
        let (data, response) = try await download(url, range: "bytes=0-\(bytes - 1)", limit: bytes, requirePartial: false, session: session)
        let tagSize = MPEGAudioScanner.id3TagSize(data)
        guard tagSize > 0 else { return data }
        if tagSize + bytes / 2 <= data.count {
            return data.subdata(in: tagSize..<data.count)
        }
        // Das Tag füllt den Ausschnitt fast ganz: Audiodaten hinter dem Tag gezielt nachladen.
        guard response.statusCode == 206 else { throw URLError(.cannotDecodeContentData) }
        let (audio, _) = try await download(url, range: "bytes=\(tagSize)-\(tagSize + bytes - 1)", limit: bytes, requirePartial: true, session: session)
        return audio
    }

    /// Ende der Datei (Suffix-Range); nur sinnvoll, wenn der Server Teilbereiche liefert.
    private static func fetchTail(_ url: URL, bytes: Int, session: URLSession) async throws -> Data {
        let (data, _) = try await download(url, range: "bytes=-\(bytes)", limit: bytes, requirePartial: true, session: session)
        return data
    }

    private static func download(_ url: URL, range: String, limit: Int, requirePartial: Bool, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue(range, forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            stream.task.cancel()
            throw URLError(.badServerResponse)
        }
        if requirePartial && http.statusCode != 206 {
            // Der Server ignoriert Teilbereiche – nicht die ganze Datei laden.
            stream.task.cancel()
            throw URLError(.resourceUnavailable)
        }
        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in stream {
            data.append(byte)
            if data.count >= limit { break }
        }
        stream.task.cancel()
        return (data, http)
    }

    /// Dekodiert einen MP3-Ausschnitt ab dem ersten sauberen Rahmen.
    private static func decodeMPEGSnippet(_ data: Data) -> DecodedAudio? {
        guard let offset = MPEGAudioScanner.firstFrameOffset(in: data) else { return nil }
        return decodeSnippet(data.subdata(in: offset..<data.count), fileExtension: "mp3")
    }

    /// Schreibt den Ausschnitt in eine temporäre Datei und liest ihn mit AVAudioFile (höchstens 90 Sekunden).
    private static func decodeSnippet(_ data: Data, fileExtension: String) -> DecodedAudio? {
        guard !data.isEmpty else { return nil }
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("klang-transition-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            try data.write(to: temporary)
            let file = try AVAudioFile(forReading: temporary)
            let sampleRate = file.processingFormat.sampleRate
            guard sampleRate > 0 else { return nil }
            return readMono(file, frames: AVAudioFramePosition(90 * sampleRate))
        } catch {
            return nil
        }
    }
}

private extension TransitionProfile {
    func contains(_ part: TransitionProfileStore.Part) -> Bool {
        switch part {
        case .head: return head != nil
        case .tail: return tail != nil
        }
    }
}
