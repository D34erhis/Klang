import Foundation

/// Eine zeitgestempelte Songtext-Zeile.
public struct LyricLine: Identifiable, Hashable, Sendable, Codable {
    public var id: Int
    /// Startzeit in Sekunden.
    public var time: TimeInterval
    public var text: String

    public init(id: Int, time: TimeInterval, text: String) {
        self.id = id
        self.time = time
        self.text = text
    }

    /// Leere Zeilen markieren instrumentale Passagen.
    public var isInstrumental: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Songtext – synchronisiert (LRC) oder als reiner Text.
public enum Lyrics: Hashable, Sendable {
    case synced([LyricLine])
    case plain([String])

    public var isSynced: Bool {
        if case .synced = self { return true }
        return false
    }

    /// Alle Zeilen als Text.
    public var textLines: [String] {
        switch self {
        case .synced(let lines): return lines.map(\.text)
        case .plain(let lines): return lines
        }
    }

    public var isEmpty: Bool {
        textLines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Parser für LRC-Dateien und Klartext-Songtexte.
public enum LyricsParser {
    /// Erkennt automatisch LRC (mit Zeitstempeln) oder Klartext.
    public static func parse(_ raw: String?) -> Lyrics? {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let synced = parseLRC(raw)
        if synced.count >= 2 {
            return .synced(synced)
        }
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { stripTags($0).trimmingCharacters(in: .whitespaces) }
        // Führende/abschließende Leerzeilen entfernen, mehrfache Leerzeilen zusammenfassen
        var cleaned: [String] = []
        for line in lines {
            if line.isEmpty, cleaned.last?.isEmpty ?? true { continue }
            cleaned.append(line)
        }
        while cleaned.last?.isEmpty == true { cleaned.removeLast() }
        let result = Lyrics.plain(cleaned)
        return result.isEmpty ? nil : result
    }

    /// Parst LRC-Text, z. B. `[01:23.45]Text` oder `[00:12.00][01:30.00]Refrain`.
    public static func parseLRC(_ raw: String) -> [LyricLine] {
        var offset: TimeInterval = 0
        var entries: [(TimeInterval, String)] = []

        let rawLines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        for rawLine in rawLines {
            var line = Substring(rawLine.trimmingCharacters(in: .whitespaces))
            var times: [TimeInterval] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let tag = line[line.index(after: line.startIndex)..<close]
                line = line[line.index(after: close)...]
                if let time = parseTimestamp(tag) {
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:") {
                    let value = tag.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces)
                    offset = (Double(value) ?? 0) / 1000
                }
            }
            guard !times.isEmpty else { continue }
            let text = stripTags(String(line)).trimmingCharacters(in: .whitespaces)
            for time in times {
                entries.append((max(time - offset, 0), text))
            }
        }

        return entries
            .sorted { $0.0 < $1.0 }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }

    /// Index der aktiven Zeile für eine Wiedergabeposition (binäre Suche).
    public static func activeLineIndex(in lines: [LyricLine], at time: TimeInterval) -> Int? {
        guard let first = lines.first, time >= first.time else { return nil }
        var low = 0
        var high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= time {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    /// `mm:ss`, `mm:ss.xx`, `mm:ss:xx` oder `hh:mm:ss.xx`.
    static func parseTimestamp(_ tag: Substring) -> TimeInterval? {
        let normalized = tag.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ":")
        guard parts.count >= 2, parts.count <= 3 else { return nil }
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber || $0 == "." } }) else { return nil }
        if parts.count == 2 {
            guard let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
            return minutes * 60 + seconds
        }
        // mm:ss:xx (Hundertstel) oder hh:mm:ss
        guard let a = Double(parts[0]), let b = Double(parts[1]), let c = Double(parts[2]) else { return nil }
        if parts[2].count == 2 && !parts[2].contains(".") && a < 60 && b < 60 && !parts[1].contains(".") {
            // Mehrdeutig: wir interpretieren 3-teilige Angaben mit kurzem letzten Teil als mm:ss:hundertstel
            return a * 60 + b + c / 100
        }
        return a * 3600 + b * 60 + c
    }

    /// Entfernt Wort-Zeitstempel (`<00:12.34>`) aus „Enhanced LRC“.
    static func stripTags(_ text: String) -> String {
        guard text.contains("<") else { return text }
        var output = ""
        var inside = false
        for character in text {
            if character == "<" { inside = true; continue }
            if character == ">" { inside = false; continue }
            if !inside { output.append(character) }
        }
        return output
    }
}
