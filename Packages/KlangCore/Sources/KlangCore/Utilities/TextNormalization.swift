import Foundation

extension String {
    /// Kleinbuchstaben, ohne Diakritika und Satzzeichen, einfache Leerzeichen –
    /// Grundlage für Suche und Duplikaterkennung.
    public var normalizedForSearch: String {
        let folded = self
            .replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "de_DE"))
            .lowercased()
        var result = ""
        result.reserveCapacity(folded.count)
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                result.append(" ")
                lastWasSpace = true
            }
        }
        if result.hasSuffix(" ") { result.removeLast() }
        return result
    }

    /// Wörter des normalisierten Strings.
    public var searchTokens: [String] {
        normalizedForSearch.split(separator: " ").map(String.init)
    }

    /// Kommt `name` als ganze Wörter in diesem Text vor? „Kanye West & Travis Scott“ enthält
    /// „Kanye West“, „Kanye West“ enthält aber nicht „Ye“.
    public func containsWords(of name: String) -> Bool {
        let words = searchTokens
        let wanted = name.searchTokens
        guard !wanted.isEmpty, words.count >= wanted.count else { return false }
        for start in 0...(words.count - wanted.count) where Array(words[start..<(start + wanted.count)]) == wanted {
            return true
        }
        return false
    }

    /// Entfernt typische Dateiendungen und Unterstriche aus Dateinamen.
    public var cleanedFileTitle: String {
        var name = self
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 {
            name = String(name[..<dot])
        }
        name = name.replacingOccurrences(of: "_", with: " ")
        while name.contains("  ") {
            name = name.replacingOccurrences(of: "  ", with: " ")
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Entfernt einfache HTML-Tags und Entities (für Beschreibungen aus dem Internet Archive).
    public var strippingHTML: String {
        var text = self
            .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "</p>", with: "\n\n", options: .caseInsensitive)
        var output = ""
        var insideTag = false
        for character in text {
            if character == "<" { insideTag = true; continue }
            if character == ">" { insideTag = false; continue }
            if !insideTag { output.append(character) }
        }
        text = output
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Textähnlichkeit für die Suche.
public enum TextSimilarity {
    /// Levenshtein-Distanz (Zeichen-basiert).
    public static func levenshtein(_ a: String, _ b: String) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previous = Array(0...rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = Swift.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[rhs.count]
    }

    /// Ähnlichkeit 0…1 auf Basis der Levenshtein-Distanz.
    public static func ratio(_ a: String, _ b: String) -> Double {
        let maxLength = max(a.count, b.count)
        guard maxLength > 0 else { return 1 }
        return 1 - Double(levenshtein(a, b)) / Double(maxLength)
    }

    /// Relevanz eines Kandidaten (bereits normalisiert) für eine Suchanfrage (bereits normalisiert), 0…1.
    public static func relevance(query: String, candidate: String) -> Double {
        guard !query.isEmpty, !candidate.isEmpty else { return 0 }
        if candidate == query { return 1 }
        if candidate.hasPrefix(query) { return 0.9 }
        let candidateTokens = candidate.split(separator: " ").map(String.init)
        let queryTokens = query.split(separator: " ").map(String.init)
        if candidateTokens.contains(where: { $0.hasPrefix(query) }) { return 0.8 }
        if candidate.contains(query) { return 0.7 }
        // Anteil der Suchwörter, die (als Präfix) vorkommen
        let matched = queryTokens.filter { token in
            candidateTokens.contains { $0.hasPrefix(token) || (token.count > 3 && ratio($0, token) > 0.75) }
        }.count
        let tokenScore = queryTokens.isEmpty ? 0 : Double(matched) / Double(queryTokens.count) * 0.65
        // Tippfehler-Toleranz
        let fuzzy = ratio(String(candidate.prefix(query.count + 2)), query) * 0.5
        return max(tokenScore, fuzzy)
    }
}
