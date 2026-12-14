import Foundation

/// Bewertet, wie gut ein Titel aus den freien Quellen zu einem Eintrag aus einer fremden Mediathek passt.
public enum TransferMatcher {
    /// Ab diesem Wert gilt ein Titel als gefunden.
    public static let acceptanceThreshold = 0.78
    /// Unter diesem Wert wird eine Zuordnung in der App als „unsicher“ markiert.
    public static let confidentThreshold = 0.88

    public struct Score: Sendable, Equatable {
        public var total: Double
        public var title: Double
        public var artist: Double?

        public var isAcceptable: Bool {
            if let artist {
                return total >= TransferMatcher.acceptanceThreshold && title >= 0.75 && artist >= 0.6
            }
            // Ohne Interpret (z. B. Spotify-Link): nur bei (fast) identischem Titel
            return title >= 0.97
        }
    }

    /// Bewertet einen Kandidaten.
    public static func score(entry: TransferEntry, candidate: Track) -> Score {
        let entryTitle = TrackTitleCleaner.coreTitle(entry.title)
        let candidateTitle = TrackTitleCleaner.coreTitle(candidate.title)

        var titleScore = similarity(entryTitle, candidateTitle)
        var artistScore: Double? = entry.artist.isEmpty ? nil : artistSimilarity(entry.artist, candidate.artistName)

        // Hochgeladene Titel im Format „Interpret - Titel“ (z. B. auf Audius) berücksichtigen
        let split = TransferFileParser.splitArtistTitle(candidate.title)
        if !split.artist.isEmpty {
            let splitTitle = similarity(entryTitle, TrackTitleCleaner.coreTitle(split.title))
            if !entry.artist.isEmpty {
                let splitArtist = artistSimilarity(entry.artist, split.artist)
                if 0.6 * splitTitle + 0.4 * splitArtist > 0.6 * titleScore + 0.4 * (artistScore ?? 0) {
                    titleScore = splitTitle
                    artistScore = splitArtist
                }
            } else if splitTitle > titleScore {
                titleScore = splitTitle
            }
        }

        var total: Double
        if let artistScore {
            total = 0.6 * titleScore + 0.4 * artistScore
        } else {
            total = titleScore * 0.8
        }

        // Dauer als Plausibilitätsprüfung
        if let expected = entry.duration, expected > 0, let actual = candidate.duration, actual > 0 {
            let difference = abs(expected - actual)
            if difference <= 3 {
                total += 0.05
            } else if difference > 30, difference / expected > 0.15 {
                total -= 0.15
            }
        }
        return Score(total: min(max(total, 0), 1), title: titleScore, artist: artistScore)
    }

    /// Bester passender Kandidat oder `nil`.
    public static func bestMatch(for entry: TransferEntry, in candidates: [Track]) -> (track: Track, score: Double)? {
        var best: (track: Track, score: Double)?
        for candidate in candidates where candidate.streamURL != nil {
            let result = score(entry: entry, candidate: candidate)
            guard result.isAcceptable else { continue }
            if best == nil || result.total > best!.score {
                best = (candidate, result.total)
            }
        }
        return best
    }

    /// Ähnlichkeit zweier normalisierter Titel: Zeichen- und Wortebene.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        let characterRatio = TextSimilarity.ratio(lhs, rhs)
        let lhsTokens = Set(lhs.split(separator: " "))
        let rhsTokens = Set(rhs.split(separator: " "))
        let common = lhsTokens.intersection(rhsTokens).count
        let tokenRatio = Double(common * 2) / Double(lhsTokens.count + rhsTokens.count)
        return max(characterRatio, tokenRatio)
    }

    /// Ähnlichkeit von Interpreten – berücksichtigt mehrere Beteiligte („A, B“, „A & B“, „A feat. B“).
    static func artistSimilarity(_ expected: String, _ actual: String) -> Double {
        let expectedVariants = artistVariants(expected)
        let actualVariants = artistVariants(actual)
        var best = 0.0
        for lhs in expectedVariants {
            for rhs in actualVariants {
                if lhs == rhs { return 1 }
                var value = similarity(lhs, rhs)
                // „the beatles“ ↔ „beatles“, „rick astley“ ↔ „rick astley official“
                if lhs.count >= 4, rhs.count >= 4, lhs.contains(rhs) || rhs.contains(lhs) {
                    value = max(value, 0.9)
                }
                best = max(best, value)
            }
        }
        return best
    }

    static func artistVariants(_ artist: String) -> [String] {
        let full = artist.normalizedForSearch
        var variants: [String] = full.isEmpty ? [] : [full]
        let separators = [",", ";", " & ", " feat. ", " feat ", " ft. ", " ft ", " featuring ", " x ", " und ", " and ", " vs. ", " vs ", " / ", " with "]
        var parts = [artist]
        for separator in separators {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        for part in parts {
            let normalized = part.normalizedForSearch
            if !normalized.isEmpty, !variants.contains(normalized) {
                variants.append(normalized)
            }
        }
        // „The …“ ignorieren
        for variant in variants where variant.hasPrefix("the ") {
            let stripped = String(variant.dropFirst(4))
            if !variants.contains(stripped) { variants.append(stripped) }
        }
        return variants
    }
}
