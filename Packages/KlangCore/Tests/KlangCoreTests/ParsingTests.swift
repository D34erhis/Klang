import XCTest
@testable import KlangCore

final class LyricsTests: XCTestCase {
    func testParsesSyncedLRCWithMultipleTimestampsAndOffset() {
        let lrc = """
        [ar:Testband]
        [ti:Testlied]
        [offset:+500]
        [00:12.50]Erste Zeile
        [00:15.00][01:20.00]Refrain
        [00:18.20]<00:18.20>Wort <00:18.90>für <00:19.40>Wort
        [00:25.00]
        """
        guard case .synced(let lines)? = LyricsParser.parse(lrc) else {
            return XCTFail("LRC nicht erkannt")
        }
        XCTAssertEqual(lines.map(\.text), ["Erste Zeile", "Refrain", "Wort für Wort", "", "Refrain"])
        XCTAssertEqual(lines[0].time, 12.0, accuracy: 0.001)
        XCTAssertEqual(lines[4].time, 79.5, accuracy: 0.001)
        XCTAssertTrue(lines[3].isInstrumental)
    }

    func testActiveLineIndex() {
        let lines = LyricsParser.parseLRC("[00:01.00]a\n[00:05.00]b\n[00:09.00]c")
        XCTAssertNil(LyricsParser.activeLineIndex(in: lines, at: 0.5))
        XCTAssertEqual(LyricsParser.activeLineIndex(in: lines, at: 1.0), 0)
        XCTAssertEqual(LyricsParser.activeLineIndex(in: lines, at: 6), 1)
        XCTAssertEqual(LyricsParser.activeLineIndex(in: lines, at: 100), 2)
    }

    func testPlainLyricsAreCleaned() {
        let text = "\n\nZeile eins\r\nZeile zwei\n\n\n\nStrophe zwei\n\n"
        guard case .plain(let lines)? = LyricsParser.parse(text) else {
            return XCTFail("Klartext nicht erkannt")
        }
        XCTAssertEqual(lines, ["Zeile eins", "Zeile zwei", "", "Strophe zwei"])
    }

    func testEmptyLyricsReturnNil() {
        XCTAssertNil(LyricsParser.parse("   \n  "))
        XCTAssertNil(LyricsParser.parse(nil))
    }

    func testTimestampFormats() {
        XCTAssertEqual(LyricsParser.parseTimestamp("01:02.50") ?? -1, 62.5, accuracy: 0.001)
        XCTAssertEqual(LyricsParser.parseTimestamp("01:02:50") ?? -1, 62.5, accuracy: 0.001)
        XCTAssertEqual(LyricsParser.parseTimestamp("1:01:02.5") ?? -1, 3662.5, accuracy: 0.001)
        XCTAssertNil(LyricsParser.parseTimestamp("ar:Band"))
    }
}

final class FormattingTests: XCTestCase {
    func testDurations() {
        XCTAssertEqual(KlangFormat.duration(0), "0:00")
        XCTAssertEqual(KlangFormat.duration(65), "1:05")
        XCTAssertEqual(KlangFormat.duration(3723), "1:02:03")
        XCTAssertEqual(KlangFormat.duration(-83), "-1:23")
        XCTAssertEqual(KlangFormat.duration(nil), "--:--")
        XCTAssertEqual(KlangFormat.duration(.infinity), "--:--")
    }

    func testLongDuration() {
        XCTAssertEqual(KlangFormat.longDuration(45 * 60), "45 Minuten")
        XCTAssertEqual(KlangFormat.longDuration(60), "1 Minute")
        XCTAssertEqual(KlangFormat.longDuration(72 * 60), "1 Std. 12 Min.")
        XCTAssertEqual(KlangFormat.longDuration(120 * 60), "2 Std.")
    }

    func testNumbers() {
        XCTAssertEqual(KlangFormat.compactNumber(999), "999")
        XCTAssertEqual(KlangFormat.compactNumber(12345), "12.345")
        XCTAssertEqual(KlangFormat.compactNumber(1_162_397), "1,2 Mio.")
        XCTAssertEqual(KlangFormat.compactNumber(3_000_000), "3 Mio.")
        XCTAssertEqual(KlangFormat.plays(1), "1 Wiedergabe")
        XCTAssertEqual(KlangFormat.fileSize(10_764_625), "10,3 MB")
    }

    func testHistorySectionTitles() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = DateParser.parse("2026-12-14T12:00:00Z")!
        XCTAssertEqual(KlangFormat.historySectionTitle(for: now, now: now, calendar: calendar), "Heute")
        XCTAssertEqual(KlangFormat.historySectionTitle(for: now.addingTimeInterval(-86_400), now: now, calendar: calendar), "Gestern")
        XCTAssertEqual(KlangFormat.historySectionTitle(for: now.addingTimeInterval(-3 * 86_400), now: now, calendar: calendar), "Freitag")
        XCTAssertEqual(KlangFormat.historySectionTitle(for: DateParser.parse("2026-03-12")!, now: now, calendar: calendar), "12. März 2026")
    }
}

final class TextTests: XCTestCase {
    func testNormalization() {
        XCTAssertEqual("  Beyoncé – Déjà Vu!! ".normalizedForSearch, "beyonce deja vu")
        XCTAssertEqual("Straße".normalizedForSearch, "strasse")
        XCTAssertEqual("ProleteR_-_01_-_April_Showers.mp3".cleanedFileTitle, "ProleteR - 01 - April Showers")
    }

    func testHTMLStripping() {
        XCTAssertEqual("<p>Hallo &amp; <b>Welt</b></p><br>Zeile".strippingHTML, "Hallo & Welt\n\nZeile")
    }

    func testRelevance() {
        XCTAssertEqual(TextSimilarity.relevance(query: "lofi", candidate: "lofi"), 1)
        XCTAssertGreaterThan(TextSimilarity.relevance(query: "lofi", candidate: "lofi beats"), TextSimilarity.relevance(query: "lofi", candidate: "chill lofi"))
        XCTAssertGreaterThan(TextSimilarity.relevance(query: "skrilex", candidate: "skrillex"), 0.3, "Tippfehler werden toleriert")
        XCTAssertEqual(TextSimilarity.levenshtein("kitten", "sitting"), 3)
    }

    func testDates() {
        let iso = DateParser.parse("2026-12-08T19:21:28.519588Z")
        XCTAssertNotNil(iso)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.year, from: iso!), 2026)
        XCTAssertNotNil(DateParser.parse("2012-03-21"))
        XCTAssertNotNil(DateParser.parse("1977"))
        XCTAssertNotNil(DateParser.parse("Fri Jan 01 2021 00:00:00 GMT+0000 (Coordinated Universal Time)"))
        XCTAssertNil(DateParser.parse(""))
        XCTAssertNil(DateParser.parse("kein datum"))
    }

    func testLicenses() {
        XCTAssertEqual(License.creativeCommons(fromURLString: "http://creativecommons.org/licenses/by-nc-nd/3.0/")?.name, "CC BY-NC-ND 3.0")
        XCTAssertEqual(License.creativeCommons(fromURLString: "https://creativecommons.org/publicdomain/zero/1.0/")?.name, "CC0 (gemeinfrei)")
        XCTAssertEqual(License.creativeCommons(code: "by-sa", version: "4.0").name, "CC BY-SA 4.0")
        XCTAssertNil(License.creativeCommons(fromURLString: nil))
    }

    func testURLBuildingEncodesPlus() throws {
        let url = try URL.build("https://example.com", path: "/s", query: [("q", "C++ & Rock"), ("skip", nil)])
        XCTAssertEqual(url.absoluteString, "https://example.com/s?q=C%2B%2B%20%26%20Rock")
        XCTAssertEqual(URL.encodePathComponent("01. Song #1.mp3"), "01.%20Song%20%231.mp3")
    }

    func testArtworkSizeSelection() {
        let artwork = Artwork(small: URL(string: "https://a/s"), medium: URL(string: "https://a/m"), large: URL(string: "https://a/l"))
        XCTAssertEqual(artwork.url(forPointSize: 44)?.absoluteString, "https://a/s")
        XCTAssertEqual(artwork.url(forPointSize: 160)?.absoluteString, "https://a/m")
        XCTAssertEqual(artwork.url(forPointSize: 320)?.absoluteString, "https://a/l")
        XCTAssertEqual(URL(string: "http://x.de/logo.png")?.upgradedToHTTPS.absoluteString, "https://x.de/logo.png")
    }

    func testGenreMatching() {
        XCTAssertEqual(Genre.matching("Hip-Hop/Rap")?.id, "hiphop")
        XCTAssertEqual(Genre.matching("classical")?.id, "classical")
        XCTAssertEqual(Genre.matching("Klassik")?.id, "classical")
        XCTAssertNil(Genre.matching("Unbekanntes Genre XYZ"))
        XCTAssertEqual(Set(Genre.all.map(\.id)).count, Genre.all.count, "Genre-IDs sind eindeutig")
        XCTAssertEqual(Set(Mood.all.map(\.id)).count, Mood.all.count, "Stimmungs-IDs sind eindeutig")
    }

    func testCatalogIDParsing() {
        XCTAssertEqual(MusicCatalog.parseID("audius:abc")?.source, .audius)
        XCTAssertEqual(MusicCatalog.parseID("internetArchive:DWK123/01 song.mp3")?.sourceID, "DWK123/01 song.mp3")
        XCTAssertNil(MusicCatalog.parseID("unbekannt:1"))
        XCTAssertNil(MusicCatalog.parseID("ohne-trenner"))
    }
}

final class RankingTests: XCTestCase {
    func testExactTitleBeatsPopularFuzzyMatch() {
        let exact = Track(source: .audius, sourceID: "1", title: "Midnight City", artistName: "A", playCount: 10)
        let popular = Track(source: .audius, sourceID: "2", title: "City Lights at Night", artistName: "B", playCount: 5_000_000)
        let ranked = SearchRanker.sortTracks([popular, exact], query: "midnight city", order: .relevance)
        XCTAssertEqual(ranked.first?.sourceID, "1")
    }

    func testDeduplicatesAcrossSources() {
        let a = Track(source: .audius, sourceID: "1", title: "Song", artistName: "Band")
        let b = Track(source: .openverse, sourceID: "2", title: "Song!", artistName: "band")
        XCTAssertEqual(SearchRanker.sortTracks([a, b], query: "song", order: .relevance).count, 1)
    }

    func testSortOrders() {
        let old = Track(source: .audius, sourceID: "1", title: "B", artistName: "X", duration: 300, releaseDate: DateParser.parse("2010"), playCount: 5)
        let new = Track(source: .audius, sourceID: "2", title: "A", artistName: "Y", duration: 100, releaseDate: DateParser.parse("2026"), playCount: 50)
        XCTAssertEqual(SearchRanker.sortTracks([old, new], query: "", order: .newest).first?.sourceID, "2")
        XCTAssertEqual(SearchRanker.sortTracks([old, new], query: "", order: .title).first?.sourceID, "2")
        XCTAssertEqual(SearchRanker.sortTracks([old, new], query: "", order: .duration).first?.sourceID, "2")
        XCTAssertEqual(SearchRanker.sortTracks([old, new], query: "", order: .popularity).first?.sourceID, "2")
    }

    func testTopResultPrefersMatchingArtist() {
        let artist = Artist(source: .audius, sourceID: "a", name: "Skrillex", followerCount: 100_000, isVerified: true)
        let track = Track(source: .audius, sourceID: "t", title: "Skrillex Tribute", artistName: "Fan")
        let top = SearchRanker.topResult(query: "skrillex", tracks: [track], artists: [artist], albums: [], playlists: [], stations: [])
        XCTAssertEqual(top?.id, MusicItem.artist(artist).id)
    }

    func testMatchingGenres() {
        XCTAssertEqual(SearchRanker.matchingGenres("jaz").first?.id, "jazz")
        XCTAssertTrue(SearchRanker.matchingGenres("a").isEmpty)
    }
}

final class PersonalizationTests: XCTestCase {
    func testProfileWeightsRecentPlaysAndFavorites() {
        let now = Date()
        let jazz = Track(source: .audius, sourceID: "j", title: "J", artistName: "Jazzer", artistID: "audius:jz", genre: "Jazz")
        let rock = Track(source: .audius, sourceID: "r", title: "R", artistName: "Rocker", artistID: "audius:rk", genre: "Rock")
        let events = [
            ListeningEvent(track: rock, playedAt: now.addingTimeInterval(-200 * 86_400)),
            ListeningEvent(track: rock, playedAt: now.addingTimeInterval(-190 * 86_400)),
            ListeningEvent(track: jazz, playedAt: now.addingTimeInterval(-3600))
        ]
        let profile = ListeningProfile.build(events: events, favorites: [], now: now)
        XCTAssertEqual(profile.topGenres.first, "Jazz")
        XCTAssertEqual(profile.topArtists.first?.name, "Jazzer")
        let withFavorite = ListeningProfile.build(events: events, favorites: [rock], now: now)
        XCTAssertEqual(withFavorite.topGenres.first, "Rock")
    }

    func testRediscoverAndMostPlayed() {
        let now = Date()
        let a = Track(source: .audius, sourceID: "a", title: "A", artistName: "X")
        let b = Track(source: .audius, sourceID: "b", title: "B", artistName: "X")
        let events = [
            ListeningEvent(track: a, playedAt: now.addingTimeInterval(-60 * 86_400)),
            ListeningEvent(track: a, playedAt: now.addingTimeInterval(-50 * 86_400)),
            ListeningEvent(track: b, playedAt: now.addingTimeInterval(-10)),
            ListeningEvent(track: b, playedAt: now.addingTimeInterval(-5)),
            ListeningEvent(track: b, playedAt: now)
        ]
        XCTAssertEqual(SmartMixBuilder.rediscover(events: events, now: now).map(\.sourceID), ["a"])
        XCTAssertEqual(SmartMixBuilder.mostPlayed(events: events).map(\.sourceID), ["b", "a"])
    }

    func testFavoritesMixStableWithinWeek() {
        let tracks = (0..<20).map { Track(source: .audius, sourceID: "\($0)", title: "\($0)", artistName: "X") }
        let first = SmartMixBuilder.favoritesMix(favorites: tracks, mostPlayed: [], seed: "2026-50")
        let second = SmartMixBuilder.favoritesMix(favorites: tracks, mostPlayed: [], seed: "2026-50")
        let otherWeek = SmartMixBuilder.favoritesMix(favorites: tracks, mostPlayed: [], seed: "2026-51")
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertNotEqual(first.map(\.id), otherWeek.map(\.id))
        XCTAssertEqual(Set(first.map(\.id)).count, 20)
    }

    func testDistinctArtistNamesSkipSharedCredits() {
        XCTAssertEqual(
            ArtistNames.distinct(["Kanye West", "¥$, Kanye West & Ty Dolla $ign", "JAŸ-Z & Kanye West", "KIDS SEE GHOSTS", "kanye west", "Kid Cudi"]),
            ["Kanye West", "KIDS SEE GHOSTS", "Kid Cudi"]
        )
        XCTAssertEqual(ArtistNames.distinct(["JAŸ-Z & Kanye West", "Kanye West & Travis Scott", "Kanye West"]), ["Kanye West"],
                       "der kürzere Name ersetzt gemeinsame Angaben")
        XCTAssertEqual(ArtistNames.distinct(["Simon & Garfunkel", "Mumford & Sons"]), ["Simon & Garfunkel", "Mumford & Sons"])
        XCTAssertEqual(ArtistNames.distinct(["A1", "B2", "C3", "D4", "E5"], limit: 4), ["A1", "B2", "C3", "D4"])
        XCTAssertEqual(ArtistNames.distinct(["", "  ", "Ye", "Kanye West"]), ["Ye", "Kanye West"], "„Ye“ ist nicht Teil von „Kanye West“")
    }

    func testFavoritesMixFillsUpWithLibrarySongs() {
        let favorite = Track(source: .audius, sourceID: "fav", title: "Lieblingssong", artistName: "A")
        let library = (0..<80).map { Track(source: .appleMusic, sourceID: "\($0)", title: "Song \($0)", artistName: "Kanye West") }
        let mix = SmartMixBuilder.favoritesMix(favorites: [favorite], mostPlayed: [], library: library + [favorite], seed: "2026-51")
        XCTAssertEqual(mix.count, 50)
        XCTAssertTrue(mix.contains { $0.id == favorite.id }, "Lieblingssongs sind immer dabei")
        XCTAssertEqual(Set(mix.map(\.id)).count, mix.count, "keine Doppelungen")
        XCTAssertEqual(mix, SmartMixBuilder.favoritesMix(favorites: [favorite], mostPlayed: [], library: library + [favorite], seed: "2026-51"), "gleiche Woche, gleicher Mix")
        XCTAssertTrue(SmartMixBuilder.favoritesMix(favorites: [], mostPlayed: [], library: [], seed: "2026-51").isEmpty)
    }
}
