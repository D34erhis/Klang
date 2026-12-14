import Foundation

/// Ein Musikgenre mit Zuordnung zu den Kategorien der einzelnen Quellen.
public struct Genre: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    /// Deutscher Anzeigename.
    public var name: String
    /// Exakter Genre-Wert der Audius-API.
    public var audiusGenre: String?
    /// Schlagwort im Radio-Browser-Verzeichnis.
    public var radioTag: String?
    /// Tag für Jamendo/Openverse.
    public var jamendoTag: String?
    /// Suchbegriff für das Internet Archive.
    public var archiveQuery: String?
    public var symbolName: String
    /// Farbverlauf für Kacheln (Hex, z. B. „#FF2D55“).
    public var gradientStartHex: String
    public var gradientEndHex: String

    public init(
        id: String,
        name: String,
        audiusGenre: String?,
        radioTag: String?,
        jamendoTag: String?,
        archiveQuery: String? = nil,
        symbolName: String,
        gradientStartHex: String,
        gradientEndHex: String
    ) {
        self.id = id
        self.name = name
        self.audiusGenre = audiusGenre
        self.radioTag = radioTag
        self.jamendoTag = jamendoTag
        self.archiveQuery = archiveQuery
        self.symbolName = symbolName
        self.gradientStartHex = gradientStartHex
        self.gradientEndHex = gradientEndHex
    }
}

extension Genre {
    /// Kuratierte Genre-Liste (Reihenfolge = Anzeige in „Entdecken“/„Suchen“).
    public static let all: [Genre] = [
        Genre(id: "pop", name: "Pop", audiusGenre: "Pop", radioTag: "pop", jamendoTag: "pop", archiveQuery: "pop", symbolName: "star.fill", gradientStartHex: "#FF375F", gradientEndHex: "#FF9F0A"),
        Genre(id: "electronic", name: "Elektronisch", audiusGenre: "Electronic", radioTag: "electronic", jamendoTag: "electronic", archiveQuery: "electronic", symbolName: "waveform", gradientStartHex: "#5E5CE6", gradientEndHex: "#0A84FF"),
        Genre(id: "hiphop", name: "Hip-Hop/Rap", audiusGenre: "Hip-Hop/Rap", radioTag: "hiphop", jamendoTag: "hiphop", archiveQuery: "hip-hop", symbolName: "music.mic", gradientStartHex: "#FF9F0A", gradientEndHex: "#FF453A"),
        Genre(id: "rock", name: "Rock", audiusGenre: "Rock", radioTag: "rock", jamendoTag: "rock", archiveQuery: "rock", symbolName: "guitars.fill", gradientStartHex: "#8E1B1B", gradientEndHex: "#FF453A"),
        Genre(id: "lofi", name: "Lo-Fi", audiusGenre: "Lo-Fi", radioTag: "lofi", jamendoTag: "lofi", archiveQuery: "lo-fi", symbolName: "headphones", gradientStartHex: "#6E5BAA", gradientEndHex: "#C69DE0"),
        Genre(id: "rnb", name: "R&B/Soul", audiusGenre: "R&B/Soul", radioTag: "soul", jamendoTag: "rnb", archiveQuery: "soul", symbolName: "heart.fill", gradientStartHex: "#AF52DE", gradientEndHex: "#FF375F"),
        Genre(id: "house", name: "House", audiusGenre: "House", radioTag: "house", jamendoTag: "house", archiveQuery: "house", symbolName: "house.fill", gradientStartHex: "#0A84FF", gradientEndHex: "#64D2FF"),
        Genre(id: "techno", name: "Techno", audiusGenre: "Techno", radioTag: "techno", jamendoTag: "techno", archiveQuery: "techno", symbolName: "metronome.fill", gradientStartHex: "#1C1C1E", gradientEndHex: "#5E5CE6"),
        Genre(id: "jazz", name: "Jazz", audiusGenre: "Jazz", radioTag: "jazz", jamendoTag: "jazz", archiveQuery: "jazz", symbolName: "music.quarternote.3", gradientStartHex: "#A2845E", gradientEndHex: "#FFD60A"),
        Genre(id: "classical", name: "Klassik", audiusGenre: "Classical", radioTag: "classical", jamendoTag: "classical", archiveQuery: "classical", symbolName: "pianokeys", gradientStartHex: "#3A3A3C", gradientEndHex: "#A2845E"),
        Genre(id: "ambient", name: "Ambient", audiusGenre: "Ambient", radioTag: "ambient", jamendoTag: "ambient", archiveQuery: "ambient", symbolName: "cloud.fill", gradientStartHex: "#30B0C7", gradientEndHex: "#5AC8FA"),
        Genre(id: "alternative", name: "Alternative", audiusGenre: "Alternative", radioTag: "alternative", jamendoTag: "alternative", archiveQuery: "alternative", symbolName: "bolt.fill", gradientStartHex: "#34C759", gradientEndHex: "#30B0C7"),
        Genre(id: "dnb", name: "Drum & Bass", audiusGenre: "Drum & Bass", radioTag: "drum and bass", jamendoTag: "drumnbass", archiveQuery: "drum and bass", symbolName: "speaker.wave.3.fill", gradientStartHex: "#FF453A", gradientEndHex: "#5E5CE6"),
        Genre(id: "dubstep", name: "Dubstep", audiusGenre: "Dubstep", radioTag: "dubstep", jamendoTag: "dubstep", archiveQuery: "dubstep", symbolName: "hifispeaker.fill", gradientStartHex: "#32D74B", gradientEndHex: "#1C1C1E"),
        Genre(id: "trap", name: "Trap", audiusGenre: "Trap", radioTag: "trap", jamendoTag: "trap", archiveQuery: "trap", symbolName: "flame.fill", gradientStartHex: "#FF6B00", gradientEndHex: "#8E1B1B"),
        Genre(id: "deephouse", name: "Deep House", audiusGenre: "Deep House", radioTag: "deep house", jamendoTag: "deephouse", archiveQuery: "deep house", symbolName: "water.waves", gradientStartHex: "#0040DD", gradientEndHex: "#30B0C7"),
        Genre(id: "metal", name: "Metal", audiusGenre: "Metal", radioTag: "metal", jamendoTag: "metal", archiveQuery: "metal", symbolName: "bolt.horizontal.fill", gradientStartHex: "#000000", gradientEndHex: "#8E8E93"),
        Genre(id: "punk", name: "Punk", audiusGenre: "Punk", radioTag: "punk", jamendoTag: "punk", archiveQuery: "punk", symbolName: "exclamationmark.triangle.fill", gradientStartHex: "#FF2D55", gradientEndHex: "#1C1C1E"),
        Genre(id: "folk", name: "Folk", audiusGenre: "Folk", radioTag: "folk", jamendoTag: "folk", archiveQuery: "folk", symbolName: "leaf.fill", gradientStartHex: "#6B8E23", gradientEndHex: "#D4A373"),
        Genre(id: "acoustic", name: "Akustik", audiusGenre: "Acoustic", radioTag: "acoustic", jamendoTag: "acoustic", archiveQuery: "acoustic", symbolName: "guitars", gradientStartHex: "#C08552", gradientEndHex: "#F2CC8F"),
        Genre(id: "latin", name: "Latin", audiusGenre: "Latin", radioTag: "latin", jamendoTag: "latin", archiveQuery: "latin", symbolName: "figure.dance", gradientStartHex: "#FF9F0A", gradientEndHex: "#FF2D55"),
        Genre(id: "reggae", name: "Reggae", audiusGenre: "Reggae", radioTag: "reggae", jamendoTag: "reggae", archiveQuery: "reggae", symbolName: "sun.max.fill", gradientStartHex: "#34C759", gradientEndHex: "#FFD60A"),
        Genre(id: "funk", name: "Funk", audiusGenre: "Funk", radioTag: "funk", jamendoTag: "funk", archiveQuery: "funk", symbolName: "sparkles", gradientStartHex: "#FF375F", gradientEndHex: "#AF52DE"),
        Genre(id: "blues", name: "Blues", audiusGenre: "Blues", radioTag: "blues", jamendoTag: "blues", archiveQuery: "blues", symbolName: "music.note", gradientStartHex: "#0A3D91", gradientEndHex: "#5E5CE6"),
        Genre(id: "country", name: "Country", audiusGenre: "Country", radioTag: "country", jamendoTag: "country", archiveQuery: "country", symbolName: "sun.horizon.fill", gradientStartHex: "#B5651D", gradientEndHex: "#FFD60A"),
        Genre(id: "world", name: "Weltmusik", audiusGenre: "World", radioTag: "world music", jamendoTag: "world", archiveQuery: "world", symbolName: "globe.europe.africa.fill", gradientStartHex: "#00A86B", gradientEndHex: "#0A84FF"),
        Genre(id: "soundtrack", name: "Soundtrack", audiusGenre: "Soundtrack", radioTag: "soundtrack", jamendoTag: "soundtrack", archiveQuery: "soundtrack", symbolName: "film.fill", gradientStartHex: "#2C2C2E", gradientEndHex: "#FF9F0A"),
        Genre(id: "downtempo", name: "Downtempo", audiusGenre: "Downtempo", radioTag: "chillout", jamendoTag: "chillout", archiveQuery: "chillout", symbolName: "moon.stars.fill", gradientStartHex: "#1D2671", gradientEndHex: "#C33764"),
        Genre(id: "trance", name: "Trance", audiusGenre: "Trance", radioTag: "trance", jamendoTag: "trance", archiveQuery: "trance", symbolName: "circle.hexagongrid.fill", gradientStartHex: "#7F00FF", gradientEndHex: "#E100FF"),
        Genre(id: "disco", name: "Disco", audiusGenre: "Disco", radioTag: "disco", jamendoTag: "disco", archiveQuery: "disco", symbolName: "sparkles.rectangle.stack.fill", gradientStartHex: "#FF2D55", gradientEndHex: "#FFD60A"),
        Genre(id: "experimental", name: "Experimentell", audiusGenre: "Experimental", radioTag: "experimental", jamendoTag: "experimental", archiveQuery: "experimental", symbolName: "atom", gradientStartHex: "#00C7BE", gradientEndHex: "#AF52DE"),
        Genre(id: "kids", name: "Kinder", audiusGenre: "Kids", radioTag: "kids", jamendoTag: "kids", archiveQuery: "children", symbolName: "teddybear.fill", gradientStartHex: "#FFD60A", gradientEndHex: "#34C759")
    ]

    /// Findet das passende Genre zu einem Audius-Genre-Wert oder Freitext.
    public static func matching(_ value: String?) -> Genre? {
        guard let value, !value.isEmpty else { return nil }
        let normalized = value.normalizedForSearch
        if let exact = all.first(where: { ($0.audiusGenre ?? "").normalizedForSearch == normalized }) {
            return exact
        }
        return all.first(where: {
            $0.name.normalizedForSearch == normalized
                || ($0.jamendoTag ?? "").normalizedForSearch == normalized
                || ($0.radioTag ?? "").normalizedForSearch == normalized
        })
    }

    public static func with(id: String) -> Genre? {
        all.first { $0.id == id }
    }
}

/// Stimmung bzw. Aktivität für „Entdecken“.
public struct Mood: Identifiable, Codable, Hashable, Sendable {
    public enum Category: String, Codable, Sendable { case mood, activity }

    public var id: String
    public var name: String
    public var category: Category
    /// Audius-Stimmungswerte (z. B. „Peaceful“).
    public var audiusMoods: [String]
    /// Optional passende Audius-Genres.
    public var audiusGenres: [String]
    /// Optionaler Suchbegriff.
    public var query: String?
    public var symbolName: String
    public var gradientStartHex: String
    public var gradientEndHex: String

    public init(
        id: String,
        name: String,
        category: Category,
        audiusMoods: [String],
        audiusGenres: [String] = [],
        query: String? = nil,
        symbolName: String,
        gradientStartHex: String,
        gradientEndHex: String
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.audiusMoods = audiusMoods
        self.audiusGenres = audiusGenres
        self.query = query
        self.symbolName = symbolName
        self.gradientStartHex = gradientStartHex
        self.gradientEndHex = gradientEndHex
    }
}

extension Mood {
    public static let all: [Mood] = [
        Mood(id: "chill", name: "Entspannt", category: .mood, audiusMoods: ["Peaceful", "Easygoing"], symbolName: "leaf.fill", gradientStartHex: "#30B0C7", gradientEndHex: "#34C759"),
        Mood(id: "happy", name: "Gute Laune", category: .mood, audiusMoods: ["Upbeat", "Excited"], symbolName: "sun.max.fill", gradientStartHex: "#FFD60A", gradientEndHex: "#FF9F0A"),
        Mood(id: "energy", name: "Energie", category: .mood, audiusMoods: ["Energizing", "Empowering"], symbolName: "bolt.fill", gradientStartHex: "#FF453A", gradientEndHex: "#FF9F0A"),
        Mood(id: "romance", name: "Romantisch", category: .mood, audiusMoods: ["Romantic", "Sensual"], symbolName: "heart.fill", gradientStartHex: "#FF2D55", gradientEndHex: "#AF52DE"),
        Mood(id: "melancholy", name: "Melancholisch", category: .mood, audiusMoods: ["Melancholy", "Sentimental"], symbolName: "cloud.rain.fill", gradientStartHex: "#5E5CE6", gradientEndHex: "#3A3A3C"),
        Mood(id: "cool", name: "Cool", category: .mood, audiusMoods: ["Cool", "Sophisticated"], symbolName: "sunglasses.fill", gradientStartHex: "#0A84FF", gradientEndHex: "#5E5CE6"),
        Mood(id: "intense", name: "Intensiv", category: .mood, audiusMoods: ["Fiery", "Aggressive"], symbolName: "flame.fill", gradientStartHex: "#8E1B1B", gradientEndHex: "#FF453A"),
        Mood(id: "dark", name: "Düster", category: .mood, audiusMoods: ["Brooding", "Gritty"], symbolName: "moon.fill", gradientStartHex: "#1C1C1E", gradientEndHex: "#5E5CE6"),
        Mood(id: "workout", name: "Workout", category: .activity, audiusMoods: ["Energizing"], audiusGenres: ["Electronic", "Hip-Hop/Rap", "Trap"], symbolName: "figure.run", gradientStartHex: "#FF453A", gradientEndHex: "#FF2D55"),
        Mood(id: "focus", name: "Fokus", category: .activity, audiusMoods: ["Peaceful"], audiusGenres: ["Lo-Fi", "Ambient", "Classical"], symbolName: "brain.head.profile", gradientStartHex: "#30B0C7", gradientEndHex: "#5E5CE6"),
        Mood(id: "sleep", name: "Schlafen", category: .activity, audiusMoods: ["Peaceful", "Tender"], audiusGenres: ["Ambient"], query: "sleep", symbolName: "bed.double.fill", gradientStartHex: "#1D2671", gradientEndHex: "#3A3A3C"),
        Mood(id: "party", name: "Party", category: .activity, audiusMoods: ["Excited", "Upbeat"], audiusGenres: ["House", "Electronic", "Disco"], symbolName: "party.popper.fill", gradientStartHex: "#AF52DE", gradientEndHex: "#FF2D55"),
        Mood(id: "study", name: "Lernen", category: .activity, audiusMoods: ["Easygoing"], audiusGenres: ["Lo-Fi"], query: "study", symbolName: "book.fill", gradientStartHex: "#A2845E", gradientEndHex: "#6E5BAA"),
        Mood(id: "roadtrip", name: "Roadtrip", category: .activity, audiusMoods: ["Upbeat"], audiusGenres: ["Rock", "Pop", "Alternative"], symbolName: "car.fill", gradientStartHex: "#FF9F0A", gradientEndHex: "#0A84FF")
    ]

    public static var moods: [Mood] { all.filter { $0.category == .mood } }
    public static var activities: [Mood] { all.filter { $0.category == .activity } }
}
