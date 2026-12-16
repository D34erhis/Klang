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

    /// Die Musik-App startet beim ersten Titel mit der Start-ID. Kommt der aktuelle Titel davor
    /// schon einmal vor, beginnt der Abschnitt erst hinter diesem Duplikat.
    public func trimmedForUniqueStart() -> ExternalPlayerRun {
        guard let current else { return self }
        let sourceID = current.track.sourceID
        guard let duplicate = entries[..<currentIndex].lastIndex(where: { $0.track.sourceID == sourceID }) else { return self }
        let start = duplicate + 1
        return ExternalPlayerRun(entries: Array(entries[start...]), currentIndex: currentIndex - start)
    }

    /// Wo die Wiedergabe nach `seconds` Sekunden endet (Schlaf-Timer), ausgehend von `currentTime` im aktuellen Titel.
    /// - Returns: Position im Abschnitt und Sekunde im Titel; `nil`, wenn der Abschnitt vorher endet oder Dauern fehlen.
    public func endPoint(after seconds: TimeInterval, currentTime: TimeInterval) -> (index: Int, time: TimeInterval)? {
        guard seconds > 0, current != nil else { return nil }
        var remaining = seconds
        var index = currentIndex
        var position = max(currentTime, 0)
        while index < entries.count {
            guard let duration = entries[index].track.duration, duration > 0 else { return nil }
            let left = max(duration - position, 0)
            if remaining < left {
                return (index, position + remaining)
            }
            remaining -= left
            index += 1
            position = 0
        }
        return nil
    }

    /// Kürzt den Abschnitt hinter `index` (z. B. für das Ende des Schlaf-Timers).
    public func truncated(after index: Int) -> ExternalPlayerRun {
        guard index >= currentIndex, index + 1 < entries.count else { return self }
        return ExternalPlayerRun(entries: Array(entries[...index]), currentIndex: currentIndex)
    }

    /// Findet den Eintrag, den der externe Player gerade spielt.
    /// - Parameters:
    ///   - sourceID: ID des Titels beim externen Player (bei Apple Music die Store-ID)
    ///   - title: Titel, den der externe Player anzeigt (für Ersatzfassungen mit anderer ID)
    ///   - reportedIndex: Position, die der externe Player meldet (kann fehlen oder veraltet sein)
    ///   - expectedIndex: zuletzt bekannte Position (entscheidet, wenn ein Titel mehrfach vorkommt)
    public func indexOfPlaying(sourceID: String?, title: String? = nil, reportedIndex: Int?, expectedIndex: Int) -> Int? {
        if let sourceID {
            let matches = entries.indices.filter { entries[$0].track.sourceID == sourceID }
            if !matches.isEmpty {
                if let reportedIndex, matches.contains(reportedIndex) {
                    return reportedIndex
                }
                return matches.min { abs($0 - expectedIndex) < abs($1 - expectedIndex) }
            }
        }
        // Spielt der Player eine Ersatzfassung mit anderer ID (z. B. Katalog eines anderen Landes),
        // müssen Position und Titel zusammenpassen.
        guard let reportedIndex, entries.indices.contains(reportedIndex), let title,
              Self.isSameTitle(entries[reportedIndex].track.title, title)
        else { return nil }
        return reportedIndex
    }

    /// Gleicher Titel, auch wenn eine Fassung Zusätze trägt („Runaway“ und „Runaway (feat. Pusha T)“).
    /// Andere Wörter danach („Lost“ und „Lost in the World“) zählen nicht als gleicher Titel.
    static func isSameTitle(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.searchTokens
        let right = rhs.searchTokens
        guard !left.isEmpty, !right.isEmpty else { return false }
        if left == right { return true }
        let shorter = left.count <= right.count ? left : right
        let longer = left.count <= right.count ? right : left
        guard Array(longer.prefix(shorter.count)) == shorter, let next = longer.dropFirst(shorter.count).first else { return false }
        return versionMarkers.contains(next)
    }

    /// Wörter, mit denen Zusätze einer Fassung beginnen.
    private static let versionMarkers: Set<String> = [
        "feat", "ft", "featuring", "with", "prod", "remaster", "remastered", "explicit", "clean",
        "edit", "version", "radio", "album", "single", "bonus", "deluxe", "live", "mono", "stereo", "remix", "mix"
    ]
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
