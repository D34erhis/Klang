import Foundation

/// CSV-Parser nach RFC 4180: Felder in Anführungszeichen, verdoppelte Anführungszeichen,
/// Zeilenumbrüche in Feldern sowie Komma, Semikolon oder Tabulator als Trennzeichen.
public enum CSVParser {
    /// Ermittelt das Trennzeichen anhand der ersten Zeile mit Inhalt.
    public static func detectDelimiter(in text: String) -> Character {
        let candidates: [Unicode.Scalar] = [",", ";", "\t"]
        var counts: [Unicode.Scalar: Int] = [:]
        var inQuotes = false
        for scalar in text.unicodeScalars {
            if scalar == "\"" {
                inQuotes.toggle()
                continue
            }
            if !inQuotes, scalar == "\n" || scalar == "\r" {
                if counts.values.contains(where: { $0 > 0 }) { break }
                continue
            }
            if !inQuotes, candidates.contains(scalar) {
                counts[scalar, default: 0] += 1
            }
        }
        var best: Unicode.Scalar = ","
        var bestCount = 0
        for candidate in candidates where counts[candidate, default: 0] > bestCount {
            best = candidate
            bestCount = counts[candidate, default: 0]
        }
        return Character(best)
    }

    /// Zerlegt CSV-Text in Zeilen und Felder. Leere Zeilen bleiben als `[""]` erhalten
    /// (Google Takeout trennt damit Abschnitte).
    public static func parse(_ text: String, delimiter: Character? = nil) -> [[String]] {
        var source = text
        if source.hasPrefix("\u{FEFF}") { source.removeFirst() }
        let delimiterScalar = (delimiter ?? detectDelimiter(in: source)).unicodeScalars.first ?? ","
        let quote: Unicode.Scalar = "\""
        let scalars = Array(source.unicodeScalars)

        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var inQuotes = false
        var index = 0

        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
        }

        func endRow() {
            endField()
            rows.append(row)
            row = []
        }

        while index < scalars.count {
            let scalar = scalars[index]
            if inQuotes {
                if scalar == quote {
                    if index + 1 < scalars.count, scalars[index + 1] == quote {
                        field.append(quote)
                        index += 2
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(scalar)
                }
                index += 1
                continue
            }
            switch scalar {
            case quote:
                if field.isEmpty {
                    inQuotes = true
                } else {
                    field.append(scalar)
                }
            case delimiterScalar:
                endField()
            case "\r":
                endRow()
                if index + 1 < scalars.count, scalars[index + 1] == "\n" {
                    index += 1
                }
            case "\n":
                endRow()
            default:
                field.append(scalar)
            }
            index += 1
        }
        if !field.isEmpty || !row.isEmpty {
            endRow()
        }
        return rows
    }

    /// Ob eine Zeile keinen Inhalt hat.
    public static func isBlank(_ row: [String]) -> Bool {
        row.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// Tabelle mit Kopfzeile und Zugriff über alternative Spaltennamen.
public struct CSVTable: Sendable {
    public let headers: [String]
    public let rows: [[String]]

    /// Erste Zeile mit Inhalt wird zur Kopfzeile.
    public init?(rows allRows: [[String]]) {
        guard let headerIndex = allRows.firstIndex(where: { !CSVParser.isBlank($0) }) else { return nil }
        headers = allRows[headerIndex].map(CSVTable.normalizeHeader)
        rows = allRows[(headerIndex + 1)...].filter { !CSVParser.isBlank($0) }
    }

    public static func normalizeHeader(_ header: String) -> String {
        var value = header
        if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        return value
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Index der ersten vorhandenen Spalte aus der Liste alternativer Namen.
    public func column(_ aliases: [String]) -> Int? {
        for alias in aliases {
            if let index = headers.firstIndex(of: alias) { return index }
        }
        return nil
    }

    /// Alle Spalten, deren Name mit dem Präfix beginnt (z. B. „artist name 1“, „artist name 2“).
    public func columns(withPrefix prefix: String) -> [Int] {
        headers.indices.filter { headers[$0].hasPrefix(prefix) }
    }

    public func has(_ aliases: [String]) -> Bool { column(aliases) != nil }

    public func value(_ row: [String], _ column: Int?) -> String? {
        guard let column, column < row.count else { return nil }
        let value = row[column].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
