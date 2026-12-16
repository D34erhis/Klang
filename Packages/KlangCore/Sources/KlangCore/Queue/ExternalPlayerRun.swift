import Foundation

/// Ein zusammenhängender Abschnitt der Warteschlange, den ein externer Player
/// (die Musik-App von Apple für Apple-Music-Titel) als eigene Warteschlange abspielt.
///
/// Der externe Player spielt auch weiter, wenn die App im Hintergrund pausiert ist.
/// Deshalb bekommt er nicht nur den aktuellen Titel, sondern alle benachbarten Titel derselben Art:
/// davor (für „Zurück“ auf dem Sperrbildschirm) und danach (für das automatische Weiterspielen).
public struct ExternalPlayerRun: Equatable, Sendable {
    /// Einträge in Abspielreihenfolge.
    public var entries: [QueueEntry]
    /// Position des aktuellen Titels in `entries`.
    public var currentIndex: Int

    public init(entries: [QueueEntry], currentIndex: Int) {
        self.entries = entries
        self.currentIndex = currentIndex
    }

    public var current: QueueEntry? {
        entries.indices.contains(currentIndex) ? entries[currentIndex] : nil
    }

    /// Ob der Abschnitt dieselben Einträge in derselben Reihenfolge enthält.
    public func hasSameEntries(as other: ExternalPlayerRun) -> Bool {
        entries.map(\.id) == other.entries.map(\.id)
    }

    /// Findet den Eintrag, den der externe Player gerade spielt.
    /// - Parameters:
    ///   - sourceID: ID des Titels beim externen Player (bei Apple Music die Store-ID)
    ///   - reportedIndex: Position, die der externe Player meldet (kann fehlen oder veraltet sein)
    ///   - expectedIndex: zuletzt bekannte Position (entscheidet, wenn ein Titel mehrfach vorkommt)
    public func indexOfPlaying(sourceID: String, reportedIndex: Int?, expectedIndex: Int) -> Int? {
        let matches = entries.indices.filter { entries[$0].track.sourceID == sourceID }
        guard !matches.isEmpty else { return nil }
        if let reportedIndex, matches.contains(reportedIndex) {
            return reportedIndex
        }
        return matches.min { abs($0 - expectedIndex) < abs($1 - expectedIndex) }
    }
}

extension PlaybackQueue {
    /// Einträge, die `goBack()` nacheinander liefern würde – in Abspielreihenfolge (ohne Wiederholen am Anfang).
    public var previousEntries: [QueueEntry] {
        guard current != nil, !order.isEmpty else { return [] }
        let end = currentIsFromUserQueue ? position + 1 : position
        guard end > 0 else { return [] }
        return order[0..<min(end, order.count)].map { context[$0] }
    }

    /// Zusammenhängender Abschnitt um den aktuellen Titel, dessen Titel alle `belongs` erfüllen.
    /// - Parameters:
    ///   - maxBefore: höchstens so viele Titel davor
    ///   - maxAfter: höchstens so viele Titel danach
    ///   - includeUpcoming: `false`, wenn nach dem aktuellen Titel Schluss sein soll (Schlaf-Timer „Ende des Titels“)
    /// - Returns: `nil`, wenn der aktuelle Titel selbst nicht dazugehört.
    public func contiguousRun(
        maxBefore: Int = 100,
        maxAfter: Int = 150,
        includeUpcoming: Bool = true,
        where belongs: (Track) -> Bool
    ) -> ExternalPlayerRun? {
        guard let current, belongs(current.track) else { return nil }
        var before: [QueueEntry] = []
        for entry in previousEntries.reversed() {
            guard before.count < maxBefore, belongs(entry.track) else { break }
            before.insert(entry, at: 0)
        }
        var after: [QueueEntry] = []
        if includeUpcoming {
            for entry in upcoming {
                guard after.count < maxAfter, belongs(entry.track) else { break }
                after.append(entry)
            }
        }
        return ExternalPlayerRun(entries: before + [current] + after, currentIndex: before.count)
    }

    /// Umfasst der Abschnitt die gesamte Warteschlange (dann darf der externe Player selbst wiederholen)?
    public func runCoversWholeQueue(_ run: ExternalPlayerRun) -> Bool {
        userQueue.isEmpty && !currentIsFromUserQueue && run.entries.count == order.count
    }

    /// Macht einen vorhandenen Eintrag zum aktuellen, z. B. wenn der externe Player weitergeschaltet hat.
    /// Vorwärts wie „Weiter“, rückwärts wie „Zurück“; die Warteschlange bleibt sonst unverändert.
    /// - Returns: `false`, wenn der Eintrag nicht erreichbar ist (dann ändert sich nichts).
    @discardableResult
    public mutating func moveCurrent(toEntryID id: UUID, maxSteps: Int = 500) -> Bool {
        if current?.id == id { return true }
        if upcoming.contains(where: { $0.id == id }) {
            var copy = self
            for _ in 0..<maxSteps {
                guard let entry = copy.advance(automatic: false) else { return false }
                if entry.id == id {
                    self = copy
                    return true
                }
            }
            return false
        }
        if previousEntries.contains(where: { $0.id == id }) {
            var copy = self
            for _ in 0..<maxSteps {
                guard let entry = copy.goBack() else { return false }
                if entry.id == id {
                    self = copy
                    return true
                }
            }
        }
        return false
    }
}
