import Foundation

/// Gleicht Playlists aus anderen Diensten mit den freien Quellen ab.
///
/// Ablauf:
/// 1. `resolveLinks` ermittelt Titel/Interpret zu YouTube-, SoundCloud- und Spotify-Links (oEmbed).
/// 2. `match` sucht jeden Eintrag in den freien Katalogen und bewertet die Kandidaten.
///    Gleiche Titel in mehreren Playlists werden nur einmal gesucht.
/// Es werden ausschließlich Metadaten verglichen – Audio wird nie von fremden Diensten geladen.
public actor LibraryTransferEngine {
    public typealias Search = @Sendable (String) async throws -> [Track]
    public typealias Resolve = @Sendable (TransferEntry) async -> TransferEntry
    public typealias ProgressHandler = @Sendable (TransferProgress) -> Void

    private let search: Search
    private let resolve: Resolve
    private let concurrency: Int
    /// Bereits abgeglichene Einträge (Schlüssel: `TransferEntry.matchKey`).
    private var cache: [String: TransferMatch] = [:]

    /// Nach so vielen Fehlschlägen in Folge wird abgebrochen (z. B. offline).
    private let maxConsecutiveFailures = 8

    public init(search: @escaping Search, resolve: @escaping Resolve, concurrency: Int = 3) {
        self.search = search
        self.resolve = resolve
        self.concurrency = max(1, concurrency)
    }

    public init(catalog: MusicCatalog, resolver: OEmbedResolver = OEmbedResolver(), sources: Set<MusicSource>, concurrency: Int = 3) {
        self.init(
            search: { query in try await catalog.matchCandidates(for: query, sources: sources) },
            resolve: { entry in await resolver.resolve(entry) },
            concurrency: concurrency
        )
    }

    // MARK: - Links auflösen

    /// Ergänzt Titel und Interpret für Einträge, die nur aus einem Link bzw. einer Video-ID bestehen.
    public func resolveLinks(in playlists: [TransferPlaylist], progress: ProgressHandler? = nil) async -> [TransferPlaylist] {
        var pending: [String: TransferEntry] = [:]
        var order: [String] = []
        for playlist in playlists {
            for entry in playlist.entries where entry.needsResolution {
                let key = entry.matchKey
                if pending[key] == nil {
                    pending[key] = entry
                    order.append(key)
                }
            }
        }
        guard !order.isEmpty else { return playlists }

        let entries = order.compactMap { pending[$0] }
        let total = entries.count
        progress?(TransferProgress(phase: .resolving, completed: 0, total: total, currentText: ""))
        let resolve = self.resolve
        var resolved: [String: TransferEntry] = [:]
        let outputs = await Self.boundedMap(entries, limit: concurrency + 1, transform: { entry in
            await resolve(entry)
        }, onResult: { _, output, completed in
            progress?(TransferProgress(phase: .resolving, completed: completed, total: total, currentText: output.displayText))
            return true
        })
        for (index, output) in outputs.enumerated() {
            if let output { resolved[order[index]] = output }
        }

        return playlists.map { playlist in
            var copy = playlist
            copy.entries = playlist.entries.map { entry in
                entry.needsResolution ? (resolved[entry.matchKey] ?? entry) : entry
            }
            return copy
        }
    }

    // MARK: - Abgleich

    /// Sucht passende Titel für alle Einträge.
    /// - Throws: `KlangError`, wenn die Quellen dauerhaft nicht erreichbar sind, oder `.cancelled`.
    public func match(_ playlists: [TransferPlaylist], progress: ProgressHandler? = nil) async throws -> [TransferPlaylistResult] {
        var unique: [TransferEntry] = []
        var seen = Set<String>()
        for playlist in playlists {
            for entry in playlist.entries {
                let key = entry.matchKey
                if cache[key] == nil, seen.insert(key).inserted {
                    unique.append(entry)
                }
            }
        }
        try await lookUp(unique, progress: progress)
        return playlists.map { playlist in
            TransferPlaylistResult(
                playlist: playlist,
                matches: playlist.entries.map { entry in
                    var match = cache[entry.matchKey] ?? TransferMatch(entry: entry, track: nil, score: 0)
                    match.entry = entry
                    return match
                }
            )
        }
    }

    /// Sucht nicht gefundene Einträge eines früheren Abgleichs erneut (z. B. nachdem eine Quelle aktiviert wurde).
    public func rematch(_ results: [TransferPlaylistResult], progress: ProgressHandler? = nil) async throws -> [TransferPlaylistResult] {
        var unique: [TransferEntry] = []
        var seen = Set<String>()
        for result in results {
            for match in result.matches where match.track == nil {
                let key = match.entry.matchKey
                cache[key] = nil
                if seen.insert(key).inserted { unique.append(match.entry) }
            }
        }
        try await lookUp(unique, progress: progress)
        return results.map { result in
            var copy = result
            copy.matches = result.matches.map { match in
                guard match.track == nil, var found = cache[match.entry.matchKey] else { return match }
                found.entry = match.entry
                return found
            }
            return copy
        }
    }

    /// Leert den Zwischenspeicher.
    public func reset() {
        cache.removeAll()
    }

    private func lookUp(_ entries: [TransferEntry], progress: ProgressHandler?) async throws {
        guard !entries.isEmpty else {
            progress?(TransferProgress(phase: .matching, completed: 0, total: 0, currentText: ""))
            return
        }
        let total = entries.count
        progress?(TransferProgress(phase: .matching, completed: 0, total: total, currentText: entries[0].displayText))

        let search = self.search
        var consecutiveFailures = 0
        var aborted = false
        let limit = maxConsecutiveFailures
        let outputs = await Self.boundedMap(entries, limit: concurrency, transform: { entry in
            await Self.findMatch(for: entry, search: search)
        }, onResult: { _, output, completed in
            consecutiveFailures = output.failed ? consecutiveFailures + 1 : 0
            progress?(TransferProgress(phase: .matching, completed: completed, total: total, currentText: output.match.entry.displayText))
            if consecutiveFailures >= limit {
                aborted = true
                return false
            }
            return true
        })

        for (index, output) in outputs.enumerated() {
            guard let output, !output.failed else { continue }
            cache[entries[index].matchKey] = output.match
        }
        if Task.isCancelled { throw KlangError.cancelled }
        if aborted {
            throw KlangError.network("Die Musikquellen sind gerade nicht erreichbar. Prüfe deine Internetverbindung und versuche es erneut – bereits gefundene Titel bleiben erhalten.")
        }
    }

    struct LookupOutput: Sendable {
        var match: TransferMatch
        var failed: Bool
    }

    static func findMatch(for entry: TransferEntry, search: Search) async -> LookupOutput {
        let unmatched = TransferMatch(entry: entry, track: nil, score: 0)
        guard !entry.needsResolution, !Task.isCancelled else {
            return LookupOutput(match: unmatched, failed: false)
        }
        do {
            let query = entry.searchQuery
            let candidates = try await search(query)
            if let best = TransferMatcher.bestMatch(for: entry, in: candidates) {
                return LookupOutput(match: TransferMatch(entry: entry, track: best.track, score: best.score), failed: false)
            }
            // Nichts gefunden: nur mit dem Titel suchen (manche Quellen gewichten den Interpreten anders)
            let titleOnly = TrackTitleCleaner.clean(entry.title)
            if candidates.isEmpty, !entry.artist.isEmpty, titleOnly.normalizedForSearch.count >= 3, !Task.isCancelled {
                let more = try await search(titleOnly)
                if let best = TransferMatcher.bestMatch(for: entry, in: more) {
                    return LookupOutput(match: TransferMatch(entry: entry, track: best.track, score: best.score), failed: false)
                }
            }
            return LookupOutput(match: unmatched, failed: false)
        } catch {
            let klangError = KlangError(error)
            return LookupOutput(match: unmatched, failed: !klangError.isCancellation)
        }
    }

    // MARK: - Begrenzte Parallelität

    /// Wendet `transform` mit höchstens `limit` gleichzeitigen Aufgaben an und behält die Reihenfolge bei.
    /// `onResult` erhält Index, Ergebnis und Anzahl fertiger Elemente; `false` bricht ab.
    static func boundedMap<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        limit: Int,
        transform: @escaping @Sendable (Input) async -> Output,
        onResult: (Int, Output, Int) -> Bool
    ) async -> [Output?] {
        var results = [Output?](repeating: nil, count: inputs.count)
        await withTaskGroup(of: (Int, Output).self) { group in
            var nextIndex = 0
            while nextIndex < min(limit, inputs.count) {
                let index = nextIndex
                let input = inputs[index]
                group.addTask { (index, await transform(input)) }
                nextIndex += 1
            }
            var completed = 0
            while let (index, output) = await group.next() {
                results[index] = output
                completed += 1
                guard onResult(index, output, completed), !Task.isCancelled else {
                    group.cancelAll()
                    break
                }
                if nextIndex < inputs.count {
                    let next = nextIndex
                    let input = inputs[next]
                    group.addTask { (next, await transform(input)) }
                    nextIndex += 1
                }
            }
        }
        return results
    }
}
