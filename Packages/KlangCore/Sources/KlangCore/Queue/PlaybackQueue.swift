import Foundation

/// Wiederholungsmodus.
public enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case off
    case all
    case one

    /// Nächster Modus beim Antippen (aus → alle → einer → aus).
    public var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    public var displayName: String {
        switch self {
        case .off: return "Wiederholen aus"
        case .all: return "Alle wiederholen"
        case .one: return "Titel wiederholen"
        }
    }
}

/// Ein Eintrag der Warteschlange (eigene ID, damit derselbe Titel mehrfach vorkommen kann).
public struct QueueEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var track: Track

    public init(track: Track, id: UUID = UUID()) {
        self.id = id
        self.track = track
    }
}

/// Reine Warteschlangen-Logik (ohne AVFoundation) – vollständig testbar.
///
/// Aufbau wie bei Apple Music:
/// * **Kontext** – das Album/die Playlist, aus der abgespielt wird (`context` + Abspielreihenfolge `order`).
/// * **Als Nächstes** – vom Nutzer eingereihte Titel (`userQueue`), die vor dem restlichen Kontext laufen.
public struct PlaybackQueue: Codable, Sendable, Equatable {
    public private(set) var context: [QueueEntry] = []
    /// Abspielreihenfolge als Indizes in `context`.
    public private(set) var order: [Int] = []
    /// Position in `order` des aktuellen bzw. zuletzt gespielten Kontext-Eintrags.
    public private(set) var position: Int = -1
    public private(set) var userQueue: [QueueEntry] = []
    public private(set) var current: QueueEntry?
    public private(set) var currentIsFromUserQueue = false
    public private(set) var isShuffled = false
    public private(set) var history: [QueueEntry] = []
    public var repeatMode: RepeatMode = .off
    /// z. B. „Album · Name“ – für „Wiedergabe fortsetzen von …“.
    public var contextTitle: String?

    public static let historyLimit = 100

    public init() {}

    // MARK: - Abfragen

    public var isEmpty: Bool { current == nil && context.isEmpty && userQueue.isEmpty }

    /// Restliche Kontext-Einträge in Abspielreihenfolge.
    public var upcomingContext: [QueueEntry] {
        let start = position + 1
        guard start >= 0, start < order.count else { return [] }
        return order[start...].map { context[$0] }
    }

    /// Alles, was als Nächstes läuft.
    public var upcoming: [QueueEntry] { userQueue + upcomingContext }

    public var hasNext: Bool {
        !userQueue.isEmpty || position + 1 < order.count || (repeatMode != .off && !context.isEmpty)
    }

    public var hasPrevious: Bool {
        currentIsFromUserQueue ? position >= 0 : (position > 0 || (repeatMode == .all && order.count > 1))
    }

    /// Der Eintrag, der nach dem aktuellen automatisch folgen würde (für lückenloses Vorladen).
    /// Bei Zufallswiedergabe mit Wiederholung am Ende ist die neue Reihenfolge noch unbekannt → `nil`.
    public var peekNext: QueueEntry? {
        if repeatMode == .one { return current }
        if let first = userQueue.first { return first }
        if position + 1 < order.count, position + 1 >= 0 { return context[order[position + 1]] }
        if repeatMode == .all, !isShuffled, let first = order.first { return context[first] }
        return nil
    }

    /// Anzahl der verbleibenden Kontext-Einträge.
    public var remainingContextCount: Int { max(order.count - (position + 1), 0) }

    // MARK: - Start

    /// Startet die Wiedergabe einer Titelliste.
    /// - Parameters:
    ///   - tracks: Titel des Kontexts
    ///   - startIndex: Starttitel; `nil` + `shuffle` = zufälliger Start
    ///   - shuffle: Zufallswiedergabe
    ///   - title: Kontextname für die Warteschlange
    public mutating func start(with tracks: [Track], startIndex: Int? = 0, shuffle: Bool = false, title: String? = nil) {
        guard !tracks.isEmpty else { return }
        var generator = SystemRandomNumberGenerator()
        start(with: tracks, startIndex: startIndex, shuffle: shuffle, title: title, using: &generator)
    }

    public mutating func start<G: RandomNumberGenerator>(
        with tracks: [Track],
        startIndex: Int?,
        shuffle: Bool,
        title: String?,
        using generator: inout G
    ) {
        guard !tracks.isEmpty else { return }
        if let current { pushHistory(current) }
        context = tracks.map { QueueEntry(track: $0) }
        contextTitle = title
        isShuffled = shuffle
        let start: Int
        if let startIndex {
            start = min(max(startIndex, 0), tracks.count - 1)
        } else {
            start = shuffle ? Int.random(in: 0..<tracks.count, using: &generator) : 0
        }
        if shuffle {
            var rest = Array(context.indices).filter { $0 != start }
            rest.shuffle(using: &generator)
            order = [start] + rest
            position = 0
        } else {
            order = Array(context.indices)
            position = start
        }
        current = context[order[position]]
        currentIsFromUserQueue = false
    }

    // MARK: - Navigation

    /// Geht zum nächsten Eintrag.
    /// - Parameter automatic: `true`, wenn der Titel zu Ende gelaufen ist (dann greift „Titel wiederholen“).
    /// - Returns: der neue aktuelle Eintrag oder `nil`, wenn die Warteschlange zu Ende ist.
    @discardableResult
    public mutating func advance(automatic: Bool) -> QueueEntry? {
        if automatic, repeatMode == .one, let current {
            return current
        }
        if !userQueue.isEmpty {
            if let current { pushHistory(current) }
            current = userQueue.removeFirst()
            currentIsFromUserQueue = true
            return current
        }
        if position + 1 < order.count {
            if let current { pushHistory(current) }
            position += 1
            current = context[order[position]]
            currentIsFromUserQueue = false
            return current
        }
        if repeatMode != .off, !context.isEmpty {
            if let current { pushHistory(current) }
            if isShuffled {
                var generator = SystemRandomNumberGenerator()
                reshuffle(keepingFirst: nil, using: &generator)
            }
            position = 0
            current = context[order[position]]
            currentIsFromUserQueue = false
            return current
        }
        return nil
    }

    /// Geht zum vorherigen Eintrag (das Zurückspulen innerhalb eines Titels übernimmt der Player).
    @discardableResult
    public mutating func goBack() -> QueueEntry? {
        if currentIsFromUserQueue {
            guard position >= 0, position < order.count else { return nil }
            if let current { userQueue.insert(current, at: 0) }
            current = context[order[position]]
            currentIsFromUserQueue = false
            return current
        }
        if position > 0 {
            position -= 1
            current = context[order[position]]
            return current
        }
        if repeatMode == .all, order.count > 1 {
            position = order.count - 1
            current = context[order[position]]
            return current
        }
        return nil
    }

    /// Springt an den Anfang des Kontexts (z. B. nachdem ein Album zu Ende gespielt wurde).
    @discardableResult
    public mutating func rewindToStart() -> QueueEntry? {
        guard !order.isEmpty else { return current }
        position = 0
        current = context[order[0]]
        currentIsFromUserQueue = false
        return current
    }

    /// Springt zu einem Eintrag aus „Als Nächstes“; davorliegende Einträge werden übersprungen.
    @discardableResult
    public mutating func jumpToUserQueue(index: Int) -> QueueEntry? {
        guard userQueue.indices.contains(index) else { return nil }
        if let current { pushHistory(current) }
        let entry = userQueue[index]
        userQueue.removeFirst(index + 1)
        current = entry
        currentIsFromUserQueue = true
        return entry
    }

    /// Springt zu einem Eintrag des restlichen Kontexts (Offset relativ zu `upcomingContext`).
    @discardableResult
    public mutating func jumpToUpcomingContext(offset: Int) -> QueueEntry? {
        let target = position + 1 + offset
        guard offset >= 0, target < order.count else { return nil }
        if let current { pushHistory(current) }
        position = target
        current = context[order[position]]
        currentIsFromUserQueue = false
        return current
    }

    // MARK: - Zufallswiedergabe

    public mutating func setShuffle(_ enabled: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffle(enabled, using: &generator)
    }

    public mutating func setShuffle<G: RandomNumberGenerator>(_ enabled: Bool, using generator: inout G) {
        guard enabled != isShuffled else { return }
        isShuffled = enabled
        guard !context.isEmpty else { return }
        let currentContextIndex: Int? = (position >= 0 && position < order.count) ? order[position] : nil
        if enabled {
            reshuffle(keepingFirst: currentContextIndex, using: &generator)
            position = currentContextIndex == nil ? -1 : 0
        } else {
            order = Array(context.indices)
            position = currentContextIndex ?? -1
        }
    }

    private mutating func reshuffle<G: RandomNumberGenerator>(keepingFirst first: Int?, using generator: inout G) {
        var rest = Array(context.indices).filter { $0 != first }
        rest.shuffle(using: &generator)
        if let first {
            order = [first] + rest
        } else {
            order = rest
        }
    }

    // MARK: - Bearbeiten

    /// „Als Nächstes spielen“.
    public mutating func playNext(_ tracks: [Track]) {
        userQueue.insert(contentsOf: tracks.map { QueueEntry(track: $0) }, at: 0)
    }

    /// „Zuletzt spielen“.
    public mutating func playLater(_ tracks: [Track]) {
        userQueue.append(contentsOf: tracks.map { QueueEntry(track: $0) })
    }

    /// Hängt Titel an den Kontext an (z. B. Autoplay/Sender).
    public mutating func appendToContext(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        let startIndex = context.count
        context.append(contentsOf: tracks.map { QueueEntry(track: $0) })
        var newIndices = Array(startIndex..<context.count)
        if isShuffled { newIndices.shuffle() }
        order.append(contentsOf: newIndices)
    }

    /// Entfernt Einträge aus „Als Nächstes“.
    public mutating func removeFromUserQueue(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where userQueue.indices.contains(index) {
            userQueue.remove(at: index)
        }
    }

    public mutating func moveInUserQueue(from source: IndexSet, to destination: Int) {
        userQueue.relocate(fromOffsets: source, toOffset: destination)
    }

    /// Entfernt Einträge aus dem restlichen Kontext (Offsets relativ zu `upcomingContext`).
    public mutating func removeUpcomingContext(at offsets: IndexSet) {
        let base = position + 1
        for offset in offsets.sorted(by: >) {
            let index = base + offset
            if index >= 0, index < order.count {
                order.remove(at: index)
            }
        }
    }

    /// Verschiebt Einträge im restlichen Kontext (Offsets relativ zu `upcomingContext`).
    public mutating func moveUpcomingContext(from source: IndexSet, to destination: Int) {
        let base = position + 1
        guard base >= 0, base <= order.count else { return }
        var upcoming = Array(order[base...])
        upcoming.relocate(fromOffsets: source, toOffset: destination)
        order.replaceSubrange(base..., with: upcoming)
    }

    public mutating func clearUserQueue() {
        userQueue.removeAll()
    }

    /// Leert alles nach dem aktuellen Titel.
    public mutating func clearUpcoming() {
        userQueue.removeAll()
        if position + 1 < order.count {
            order.removeSubrange((position + 1)...)
        }
    }

    public mutating func clearHistory() {
        history.removeAll()
    }

    /// Setzt alles zurück.
    public mutating func reset() {
        self = PlaybackQueue()
    }

    /// Aktualisiert Metadaten eines Titels überall in der Warteschlange.
    public mutating func update(_ track: Track) {
        for index in context.indices where context[index].track.id == track.id {
            context[index].track = track
        }
        for index in userQueue.indices where userQueue[index].track.id == track.id {
            userQueue[index].track = track
        }
        if current?.track.id == track.id {
            current?.track = track
        }
    }

    private mutating func pushHistory(_ entry: QueueEntry) {
        history.append(entry)
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }
}

extension Array {
    /// Verschiebt Elemente (wie `move(fromOffsets:toOffset:)` aus SwiftUI, aber plattformunabhängig).
    public mutating func relocate(fromOffsets source: IndexSet, toOffset destination: Int) {
        let validSource = source.filter { $0 >= 0 && $0 < count }
        guard !validSource.isEmpty else { return }
        let moving = validSource.map { self[$0] }
        let removedBeforeDestination = validSource.filter { $0 < destination }.count
        for index in validSource.sorted(by: >) {
            remove(at: index)
        }
        let insertAt = Swift.min(Swift.max(destination - removedBeforeDestination, 0), count)
        insert(contentsOf: moving, at: insertAt)
    }
}
