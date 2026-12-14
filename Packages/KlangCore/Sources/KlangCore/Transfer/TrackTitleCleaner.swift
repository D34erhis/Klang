import Foundation

/// Bereinigt Titel und Interpretennamen aus fremden Diensten für den Abgleich.
///
/// Beispiele:
/// - „Never Gonna Give You Up (Official Video) [4K Remaster]“ → „Never Gonna Give You Up“
/// - „Song - Remastered 2011“ → „Song“
/// - „Song (feat. Someone)“ → „Song“
/// - YouTube „Rick Astley - Never Gonna Give You Up“ von „RickAstleyVEVO“ → Interpret „Rick Astley“
public enum TrackTitleCleaner {
    /// Schlüsselwörter, die einen Klammerzusatz als reinen Hinweis kennzeichnen.
    private static let noiseKeywords: [String] = [
        "official", "offizielles", "video", "audio", "lyric", "lyrics", "visualizer", "visualiser",
        "remaster", "remastered", "4k", "hd", "hq", "1080p", "720p", "explicit", "clean",
        "feat", "ft.", "featuring", "with ", "prod.", "prod ", "mv", "m/v", "music video",
        "live at", "radio edit", "single version", "album version", "original mix", "extended mix",
        "bonus track", "mono", "stereo", "from ", "aus ", "deluxe", "edit)", "version"
    ]

    /// Zusätze nach „ - “, die entfernt werden (Spotify-Stil: „Titel - Remastered 2009“).
    private static let dashSuffixKeywords: [String] = [
        "remaster", "remastered", "live", "radio edit", "single version", "album version",
        "mono", "stereo", "edit", "version", "bonus track", "from ", "original mix", "explicit"
    ]

    /// Entfernt Klammerzusätze wie „(Official Video)“, „[HD]“, „(feat. X)“ und „- Remastered“.
    public static func clean(_ title: String) -> String {
        var result = title
        result = removeBracketedNoise(from: result)
        result = removeDashSuffix(from: result)
        result = removeFeaturing(from: result)
        result = result
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
        result = collapseWhitespace(result)
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: " -–|·•\"'"))
        return result.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines) : result
    }

    /// Normalisierter Kerntitel (für Vergleiche).
    public static func coreTitle(_ title: String) -> String {
        clean(title).normalizedForSearch
    }

    /// Erste:r Interpret:in aus „A, B“, „A feat. B“, „A x B“, „A; B“.
    /// „&“ und „and“ bleiben erhalten, weil sie oft Teil eines Bandnamens sind („Mumford & Sons“).
    public static func primaryArtist(_ artist: String) -> String {
        let value = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        let separators = [" feat. ", " feat ", " ft. ", " ft ", " featuring ", " x ", ",", ";", " / ", " vs. ", " vs "]
        var cut = value.endIndex
        for separator in separators {
            if let range = value.range(of: separator, options: .caseInsensitive),
               range.lowerBound > value.startIndex,
               range.lowerBound < cut {
                cut = range.lowerBound
            }
        }
        return String(value[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Bereinigt Kanalnamen von YouTube („RickAstleyVEVO“, „Rick Astley - Topic“, „Rick Astley Official“).
    public static func cleanChannelName(_ channel: String) -> String {
        var value = channel.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - Topic", " – Topic", "VEVO", "Vevo", " Official", " - Official", " (Official)", " Music", " Offiziell"] {
            if value.hasSuffix(suffix), value.count > suffix.count {
                value = String(value.dropLast(suffix.count))
            }
        }
        // „RickAstley“ → „Rick Astley“ (CamelCase trennen, nur wenn keine Leerzeichen vorhanden sind)
        if !value.contains(" "), value.count > 3 {
            var spaced = ""
            var previous: Character?
            for character in value {
                if let previous, character.isUppercase, previous.isLowercase {
                    spaced.append(" ")
                }
                spaced.append(character)
                previous = character
            }
            value = spaced
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Zerlegt einen YouTube-Videotitel in Interpret und Titel.
    /// - Parameter channel: Kanalname (oEmbed `author_name`).
    public static func splitVideoTitle(_ videoTitle: String, channel: String?) -> (artist: String, title: String) {
        let normalizedTitle = videoTitle
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
            .replacingOccurrences(of: "\u{2012}", with: "-")
        let channelName = channel.map(cleanChannelName) ?? ""
        let isTopicChannel = channel?.hasSuffix("- Topic") == true || channel?.hasSuffix("– Topic") == true

        for separator in [" - ", " | ", " — ", ": "] {
            if let range = normalizedTitle.range(of: separator) {
                let left = String(normalizedTitle[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(normalizedTitle[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard !left.isEmpty, !right.isEmpty else { continue }
                // „Titel - Interpret“ erkennen, wenn rechts der Kanal steht
                if !channelName.isEmpty,
                   right.normalizedForSearch == channelName.normalizedForSearch,
                   left.normalizedForSearch != channelName.normalizedForSearch {
                    return (channelName, clean(left))
                }
                return (left, clean(right))
            }
        }
        // Kein Trenner: Kanal ist (meist) der Interpret
        if isTopicChannel || !channelName.isEmpty {
            return (channelName, clean(normalizedTitle))
        }
        return ("", clean(normalizedTitle))
    }

    /// Entfernt „ by Interpret“ am Ende von SoundCloud-oEmbed-Titeln („Flickermood by Forss“).
    public static func stripByAuthor(_ title: String, author: String?) -> String {
        guard let author, !author.isEmpty else { return title }
        let suffix = " by \(author)"
        if title.lowercased().hasSuffix(suffix.lowercased()) {
            return String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        return title
    }

    // MARK: - Interna

    private static func removeBracketedNoise(from text: String) -> String {
        var result = text
        let pairs: [(Character, Character)] = [("(", ")"), ("[", "]"), ("{", "}"), ("【", "】")]
        for (open, close) in pairs {
            var output = ""
            var buffer = ""
            var depth = 0
            for character in result {
                if character == open {
                    if depth == 0 { buffer = "" }
                    depth += 1
                    buffer.append(character)
                } else if character == close, depth > 0 {
                    buffer.append(character)
                    depth -= 1
                    if depth == 0 {
                        let inner = buffer.dropFirst().dropLast().lowercased()
                        let isNoise = noiseKeywords.contains { inner.contains($0) }
                            || inner.range(of: #"^\d{4}$"#, options: .regularExpression) != nil
                        if !isNoise { output += buffer }
                        buffer = ""
                    }
                } else if depth > 0 {
                    buffer.append(character)
                } else {
                    output.append(character)
                }
            }
            if depth > 0 { output += buffer }
            result = output
        }
        return result
    }

    private static func removeDashSuffix(from text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
        guard let range = normalized.range(of: " - ", options: .backwards) else { return normalized }
        let suffix = normalized[range.upperBound...].lowercased()
        if dashSuffixKeywords.contains(where: { suffix.contains($0) }) {
            return String(normalized[..<range.lowerBound])
        }
        return normalized
    }

    private static func removeFeaturing(from text: String) -> String {
        var cut = text.endIndex
        for marker in [" feat. ", " feat ", " ft. ", " featuring "] {
            if let range = text.range(of: marker, options: .caseInsensitive), range.lowerBound < cut {
                cut = range.lowerBound
            }
        }
        return String(text[..<cut])
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
