import XCTest
@testable import KlangCore

final class CSVParserTests: XCTestCase {
    func testQuotedFieldsEscapedQuotesAndLineBreaks() {
        let csv = "\u{FEFF}Title,Artist,Notes\r\n\"Hello, World\",\"The \"\"Band\"\"\",\"Zeile 1\nZeile 2\"\r\nPlain,Solo,\r\n"
        let rows = CSVParser.parse(csv)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0], ["Title", "Artist", "Notes"])
        XCTAssertEqual(rows[1], ["Hello, World", "The \"Band\"", "Zeile 1\nZeile 2"])
        XCTAssertEqual(rows[2], ["Plain", "Solo", ""])
    }

    func testDetectsSemicolonAndTabDelimiters() {
        XCTAssertEqual(CSVParser.detectDelimiter(in: "Titel;Interpret\nA;B"), ";")
        XCTAssertEqual(CSVParser.detectDelimiter(in: "Title\tArtist\nA\tB"), "\t")
        XCTAssertEqual(CSVParser.detectDelimiter(in: "\"a;b\",c\n"), ",")
        XCTAssertEqual(CSVParser.parse("Titel;Interpret\nLied;Band")[1], ["Lied", "Band"])
    }

    func testTableUsesHeaderAliases() throws {
        let table = try XCTUnwrap(CSVTable(rows: CSVParser.parse("\n Track Name ,Artist Name(s)\nSong,Band")))
        XCTAssertEqual(table.headers, ["track name", "artist name(s)"])
        XCTAssertEqual(table.value(table.rows[0], table.column(["title", "track name"])), "Song")
    }
}

final class TrackTitleCleanerTests: XCTestCase {
    func testRemovesNoiseFromTitles() {
        XCTAssertEqual(TrackTitleCleaner.clean("Never Gonna Give You Up (Official Video) (4K Remaster)"), "Never Gonna Give You Up")
        XCTAssertEqual(TrackTitleCleaner.clean("Bohemian Rhapsody - Remastered 2011"), "Bohemian Rhapsody")
        XCTAssertEqual(TrackTitleCleaner.clean("Despacito ft. Daddy Yankee"), "Despacito")
        XCTAssertEqual(TrackTitleCleaner.clean("Song (feat. Someone) [Lyrics]"), "Song")
        XCTAssertEqual(TrackTitleCleaner.clean("Song (Club Remix)"), "Song (Club Remix)")
        XCTAssertEqual(TrackTitleCleaner.clean("Live Forever - Live"), "Live Forever")
        XCTAssertEqual(TrackTitleCleaner.clean("(Official Video)"), "(Official Video)")
    }

    func testPrimaryArtistAndChannelNames() {
        XCTAssertEqual(TrackTitleCleaner.primaryArtist("Calvin Harris, Dua Lipa"), "Calvin Harris")
        XCTAssertEqual(TrackTitleCleaner.primaryArtist("Luis Fonsi feat. Daddy Yankee"), "Luis Fonsi")
        XCTAssertEqual(TrackTitleCleaner.cleanChannelName("Rick Astley - Topic"), "Rick Astley")
        XCTAssertEqual(TrackTitleCleaner.cleanChannelName("LuisFonsiVEVO"), "Luis Fonsi")
    }

    func testSplitsVideoTitles() {
        let rick = TrackTitleCleaner.splitVideoTitle("Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)", channel: "Rick Astley")
        XCTAssertEqual(rick.artist, "Rick Astley")
        XCTAssertEqual(rick.title, "Never Gonna Give You Up")

        let fonsi = TrackTitleCleaner.splitVideoTitle("Luis Fonsi - Despacito ft. Daddy Yankee", channel: "LuisFonsiVEVO")
        XCTAssertEqual(fonsi.artist, "Luis Fonsi")
        XCTAssertEqual(fonsi.title, "Despacito")

        let topic = TrackTitleCleaner.splitVideoTitle("Blinding Lights", channel: "The Weeknd - Topic")
        XCTAssertEqual(topic.artist, "The Weeknd")
        XCTAssertEqual(topic.title, "Blinding Lights")

        let reversed = TrackTitleCleaner.splitVideoTitle("Flickermood - Forss", channel: "Forss")
        XCTAssertEqual(reversed.artist, "Forss")
        XCTAssertEqual(reversed.title, "Flickermood")

        XCTAssertEqual(TrackTitleCleaner.stripByAuthor("Flickermood by Forss", author: "Forss"), "Flickermood")
    }
}

final class TransferLinkParserTests: XCTestCase {
    func testClassifiesLinks() throws {
        func kind(_ text: String) throws -> TransferLinkParser.LinkKind {
            TransferLinkParser.classify(try XCTUnwrap(TransferLinkParser.url(from: text)))
        }
        XCTAssertEqual(try kind("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123"), .youtubeVideo(id: "dQw4w9WgXcQ"))
        XCTAssertEqual(try kind("https://music.youtube.com/watch?v=dQw4w9WgXcQ&feature=share"), .youtubeVideo(id: "dQw4w9WgXcQ"))
        XCTAssertEqual(try kind("youtu.be/dQw4w9WgXcQ?si=abc"), .youtubeVideo(id: "dQw4w9WgXcQ"))
        XCTAssertEqual(try kind("https://www.youtube.com/shorts/dQw4w9WgXcQ"), .youtubeVideo(id: "dQw4w9WgXcQ"))
        XCTAssertEqual(try kind("https://www.youtube.com/playlist?list=PL123"), .youtubePlaylist)
        XCTAssertEqual(try kind("https://soundcloud.com/forss/flickermood?utm_source=x"),
                       .soundcloudTrack(URL(string: "https://soundcloud.com/forss/flickermood")!))
        XCTAssertEqual(try kind("https://soundcloud.com/forss/sets/soulhack"), .soundcloudCollection)
        XCTAssertEqual(try kind("https://soundcloud.com/forss/likes"), .soundcloudCollection)
        XCTAssertEqual(try kind("https://open.spotify.com/intl-de/track/4PTG3Z6ehGkBFwjybzWkR8?si=1"), .spotifyTrack(id: "4PTG3Z6ehGkBFwjybzWkR8"))
        XCTAssertEqual(try kind("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"), .spotifyCollection)
        XCTAssertFalse(TransferLinkParser.isValidVideoID("abc"))
    }
}

final class TransferFileParserTests: XCTestCase {
    private func parse(_ text: String, file: String, service: TransferService = .file) -> TransferParseResult {
        TransferFileParser.parse(data: Data(text.utf8), fileName: file, service: service)
    }

    func testExportifyCSV() throws {
        let csv = """
        "Track URI","Track Name","Artist URI(s)","Artist Name(s)","Album Name","Track Duration (ms)","ISRC"
        "spotify:track:1","Blinding Lights","spotify:artist:1","The Weeknd","After Hours","200040","USUG11904206"
        "spotify:track:2","One Kiss (with Dua Lipa)","spotify:artist:2,spotify:artist:3","Calvin Harris,Dua Lipa","One Kiss","214846","GBARL1800368"
        """
        let result = parse(csv, file: "road_trip.csv")
        let playlist = try XCTUnwrap(result.playlists.first)
        XCTAssertEqual(playlist.name, "Road trip")
        XCTAssertEqual(playlist.service, .spotify)
        XCTAssertEqual(playlist.kind, .playlist)
        XCTAssertEqual(playlist.entries.count, 2)
        XCTAssertEqual(playlist.entries[0].duration ?? 0, 200.04, accuracy: 0.001)
        XCTAssertEqual(playlist.entries[1].isrc, "GBARL1800368")
        XCTAssertEqual(playlist.entries[1].primaryArtist, "Calvin Harris")
        XCTAssertEqual(playlist.entries[1].searchQuery, "Calvin Harris One Kiss")
    }

    func testTuneMyMusicCSVWithSeveralPlaylists() {
        let csv = """
        Track name,Artist name,Album,Playlist name,Type,ISRC
        Song A,Band A,Album A,Sommer,Playlist,
        Song B,Band B,,Sommer,Playlist,
        Song C,Band C,,Liked Songs,Favorite,
        """
        let result = parse(csv, file: "export.csv", service: .soundcloud)
        XCTAssertEqual(result.playlists.map(\.name), ["Sommer", "Lieblingssongs"])
        XCTAssertEqual(result.playlists.map(\.kind), [.playlist, .likedSongs])
        XCTAssertEqual(result.playlists[0].entries.count, 2)
        XCTAssertEqual(result.playlists[0].service, .soundcloud)
    }

    func testGoogleTakeoutLibraryAndPlaylistsAreCombined() throws {
        let library = parse("""
        Video ID,Song Title,Album Title,Artist Name 1,Artist Name 2
        dQw4w9WgXcQ,Never Gonna Give You Up,Whenever You Need Somebody,Rick Astley,
        kJQP7kiw5Fk,Despacito,VIDA,Luis Fonsi,Daddy Yankee
        """, file: "music library songs.csv")
        XCTAssertEqual(library.playlists.first?.kind, .library)
        XCTAssertEqual(library.playlists.first?.service, .youtubeMusic)
        XCTAssertEqual(library.playlists.first?.entries.last?.artist, "Luis Fonsi, Daddy Yankee")

        let playlist = parse("""
        Video ID,Playlist Video Creation Timestamp
        kJQP7kiw5Fk,2024-01-01T10:00:00+00:00
        AAAAAAAAAAA,2024-01-02T10:00:00+00:00
        """, file: "Party Mix-videos.csv")
        XCTAssertEqual(playlist.playlists.first?.name, "Party Mix")
        XCTAssertTrue(playlist.playlists.first?.entries.allSatisfy(\.needsResolution) ?? false)

        var combined = TransferParseResult()
        combined.merge(library)
        combined.merge(playlist)
        let finalized = combined.finalized()
        let party = try XCTUnwrap(finalized.playlists.first { $0.name == "Party Mix" })
        XCTAssertEqual(party.entries[0].title, "Despacito")
        XCTAssertEqual(party.entries[0].youtubeVideoID, "kJQP7kiw5Fk")
        XCTAssertTrue(party.entries[1].needsResolution)
    }

    func testOldTakeoutFormatWithMetadataBlock() throws {
        let csv = """
        Playlist Id,Channel Id,Time Created,Time Updated,Title,Description,Visibility
        PL123,UC123,2020-01-01,2020-01-02,Workout,Meine Liste,Private

        Video Id,Time Added
        dQw4w9WgXcQ,2020-01-01 10:00:00 UTC
        """
        let result = parse(csv, file: "Workout.csv")
        let playlist = try XCTUnwrap(result.playlists.first)
        XCTAssertEqual(playlist.name, "Workout")
        XCTAssertEqual(playlist.details, "Meine Liste")
        XCTAssertEqual(playlist.entries.first?.youtubeVideoID, "dQw4w9WgXcQ")
    }

    func testTakeoutPlaylistIndexOnlyGivesHint() {
        let result = parse("""
        Playlist ID,Add new videos to top,Playlist Title (Original),Playlist Title (Original Language),Playlist Create Timestamp
        PL1,False,Party Mix,,2024-01-01
        PL2,False,Workout,,2024-01-01
        """, file: "playlists.csv")
        XCTAssertTrue(result.playlists.isEmpty)
        XCTAssertTrue(result.warnings.first?.contains("-videos.csv") ?? false)
    }

    func testSpotifyPlaylistExport() throws {
        let json = """
        {"playlists":[{"name":"Roadtrip","lastModifiedDate":"2024-01-01","description":"Für <b>unterwegs</b>","items":[
          {"track":{"trackName":"Blinding Lights","artistName":"The Weeknd","albumName":"After Hours","trackUri":"spotify:track:1"},"episode":null,"localTrack":null,"addedDate":"2024-01-01"},
          {"track":null,"episode":{"episodeName":"Folge 1","showName":"Podcast"},"localTrack":null},
          {"track":null,"episode":null,"localTrack":{"uri":"spotify:local:Die+%C3%84rzte:Album:Westerland:213"}}
        ],"numberOfFollowers":0}]}
        """
        let result = parse(json, file: "Playlist1.json")
        let playlist = try XCTUnwrap(result.playlists.first)
        XCTAssertEqual(playlist.name, "Roadtrip")
        XCTAssertEqual(playlist.details, "Für unterwegs")
        XCTAssertEqual(playlist.service, .spotify)
        XCTAssertEqual(playlist.entries.count, 2)
        XCTAssertEqual(playlist.entries[1].artist, "Die Ärzte")
        XCTAssertEqual(playlist.entries[1].title, "Westerland")
        XCTAssertEqual(playlist.entries[1].duration, 213)
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testSpotifyLibraryExportBecomesLikedSongs() throws {
        let json = """
        {"tracks":[{"artist":"Daft Punk","album":"Discovery","track":"One More Time","uri":"spotify:track:1"}],
         "albums":[{"artist":"Daft Punk","album":"Discovery","uri":"spotify:album:1"}],"artists":[],"shows":[],"episodes":[]}
        """
        let result = parse(json, file: "YourLibrary.json")
        let liked = try XCTUnwrap(result.playlists.first)
        XCTAssertEqual(liked.kind, .likedSongs)
        XCTAssertEqual(liked.entries.first?.title, "One More Time")
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testStreamingHistoryBecomesTopPlaylist() throws {
        let first = parse("""
        [{"endTime":"2024-01-01 10:00","artistName":"Band A","trackName":"Hit","msPlayed":200000},
         {"endTime":"2024-01-01 10:05","artistName":"Band B","trackName":"Skip","msPlayed":5000},
         {"endTime":"2024-01-01 10:10","artistName":"Band C","trackName":"Song","msPlayed":100000}]
        """, file: "StreamingHistory_music_0.json")
        let second = parse("""
        [{"ts":"2024-02-01T10:00:00Z","ms_played":250000,"master_metadata_track_name":"Song","master_metadata_album_artist_name":"Band C","master_metadata_album_album_name":"LP"},
         {"ts":"2024-02-01T11:00:00Z","ms_played":90000,"master_metadata_track_name":null,"episode_name":"Podcast"}]
        """, file: "Streaming_History_Audio_2024.json")
        var combined = TransferParseResult()
        combined.merge(first)
        combined.merge(second)
        let top = try XCTUnwrap(combined.finalized().playlists.first)
        XCTAssertEqual(top.name, "Meistgehört auf Spotify")
        XCTAssertEqual(top.entries.map(\.title), ["Song", "Hit"])
    }

    func testYouTubeWatchHistory() throws {
        let json = """
        [{"header":"YouTube Music","title":"Watched Never Gonna Give You Up","titleUrl":"https://music.youtube.com/watch?v=dQw4w9WgXcQ","subtitles":[{"name":"Rick Astley - Topic"}],"products":["YouTube"]},
         {"header":"YouTube Music","title":"Watched Never Gonna Give You Up","titleUrl":"https://music.youtube.com/watch?v=dQw4w9WgXcQ","subtitles":[{"name":"Rick Astley - Topic"}]},
         {"header":"YouTube Music","title":"Etwas Unbekanntes","titleUrl":"https://music.youtube.com/watch?v=kJQP7kiw5Fk"},
         {"header":"YouTube","title":"Watched Katzenvideo","titleUrl":"https://www.youtube.com/watch?v=AAAAAAAAAAA"}]
        """
        let top = try XCTUnwrap(parse(json, file: "watch-history.json").finalized().playlists.first)
        XCTAssertEqual(top.name, "Meistgehört auf YouTube Music")
        XCTAssertEqual(top.entries.count, 2)
        XCTAssertEqual(top.entries[0].title, "Never Gonna Give You Up")
        XCTAssertEqual(top.entries[0].artist, "Rick Astley")
        XCTAssertTrue(top.entries[1].needsResolution)
    }

    func testM3UWithExtinfAndPaths() throws {
        let m3u = """
        #EXTM3U
        #PLAYLIST:Lieblinge
        #EXTINF:215,Die Ärzte - Westerland
        Music/Die Ärzte/Das Ist Nicht Die Ganze Wahrheit/Westerland.mp3
        Music/Kraftwerk/Autobahn/01 Autobahn.flac
        https://youtu.be/dQw4w9WgXcQ
        """
        let playlist = try XCTUnwrap(parse(m3u, file: "liste.m3u8").playlists.first)
        XCTAssertEqual(playlist.name, "Lieblinge")
        XCTAssertEqual(playlist.entries.count, 3)
        XCTAssertEqual(playlist.entries[0].artist, "Die Ärzte")
        XCTAssertEqual(playlist.entries[0].duration, 215)
        XCTAssertEqual(playlist.entries[1].artist, "Kraftwerk")
        XCTAssertEqual(playlist.entries[1].title, "Autobahn")
        XCTAssertEqual(playlist.entries[1].album, "Autobahn")
        XCTAssertEqual(playlist.entries[2].youtubeVideoID, "dQw4w9WgXcQ")
    }

    func testPLS() throws {
        let pls = """
        [playlist]
        File1=https://soundcloud.com/forss/flickermood
        Title1=Forss - Flickermood
        Length1=213
        File2=/music/Band - Lied.mp3
        NumberOfEntries=2
        """
        let playlist = try XCTUnwrap(parse(pls, file: "radio.pls").playlists.first)
        XCTAssertEqual(playlist.entries.map(\.title), ["Flickermood", "Lied"])
        XCTAssertEqual(playlist.entries.map(\.artist), ["Forss", "Band"])
    }

    func testPastedTextWithLinksAndLines() throws {
        let text = """
        1. Daft Punk - One More Time
        • Kraftwerk – Das Model
        https://soundcloud.com/forss/flickermood https://www.youtube.com/watch?v=dQw4w9WgXcQ
        https://soundcloud.com/forss/sets/soulhack
        Nur ein Titel
        """
        let result = TransferFileParser.parse(text: text)
        let playlist = try XCTUnwrap(result.playlists.first)
        XCTAssertEqual(playlist.entries.count, 5)
        XCTAssertEqual(playlist.entries[0].artist, "Daft Punk")
        XCTAssertEqual(playlist.entries[1].title, "Das Model")
        XCTAssertEqual(playlist.entries[2].link?.absoluteString, "https://soundcloud.com/forss/flickermood")
        XCTAssertEqual(playlist.entries[3].youtubeVideoID, "dQw4w9WgXcQ")
        XCTAssertEqual(playlist.entries[4].artist, "")
        XCTAssertEqual(result.warnings.count, 1)
    }

    func testDurationParsing() {
        XCTAssertEqual(TransferFileParser.parseDuration("3:35", header: "duration"), 215)
        XCTAssertEqual(TransferFileParser.parseDuration("1:02:03", header: nil), 3723)
        XCTAssertEqual(TransferFileParser.parseDuration("215000", header: "duration (ms)"), 215)
        XCTAssertEqual(TransferFileParser.parseDuration("215", header: "duration"), 215)
        XCTAssertNil(TransferFileParser.parseDuration("abc", header: nil))
    }

    func testUnsupportedFilesGiveWarnings() {
        XCTAssertFalse(parse("x", file: "song.mp3").warnings.isEmpty)
        XCTAssertFalse(parse("{\"foo\":1}", file: "Userdata.json").warnings.isEmpty)
        XCTAssertFalse(parse("nope", file: "kaputt.json").warnings.isEmpty)
    }
}

final class TransferMatcherTests: XCTestCase {
    private func track(_ title: String, _ artist: String, duration: TimeInterval? = nil) -> Track {
        Track(source: .audius, sourceID: UUID().uuidString, title: title, artistName: artist, duration: duration,
              streamURL: URL(string: "https://example.com/\(UUID().uuidString)"))
    }

    func testAcceptsMatchingTitleAndArtist() throws {
        let entry = TransferEntry(title: "Never Gonna Give You Up - Remastered 2022", artist: "Rick Astley", duration: 213)
        let best = try XCTUnwrap(TransferMatcher.bestMatch(for: entry, in: [
            track("Never Gonna Give You Up (Cover)", "Some Band", duration: 200),
            track("Never Gonna Give You Up", "Rick Astley", duration: 214)
        ]))
        XCTAssertEqual(best.track.artistName, "Rick Astley")
        XCTAssertGreaterThan(best.score, TransferMatcher.confidentThreshold)
    }

    func testRejectsSameTitleFromOtherArtist() {
        let entry = TransferEntry(title: "Yellow", artist: "Coldplay")
        XCTAssertNil(TransferMatcher.bestMatch(for: entry, in: [track("Yellow", "Indie Garage Band")]))
    }

    func testHandlesUploadsNamedArtistDashTitle() {
        let entry = TransferEntry(title: "Flickermood", artist: "Forss")
        let best = TransferMatcher.bestMatch(for: entry, in: [track("Forss - Flickermood", "netlabel uploads")])
        XCTAssertNotNil(best)
    }

    func testArtistVariantsAndFeaturing() {
        let entry = TransferEntry(title: "One Kiss", artist: "Calvin Harris, Dua Lipa")
        XCTAssertNotNil(TransferMatcher.bestMatch(for: entry, in: [track("One Kiss (feat. Dua Lipa)", "Calvin Harris")]))
        let beatles = TransferEntry(title: "Let It Be", artist: "The Beatles")
        XCTAssertNotNil(TransferMatcher.bestMatch(for: beatles, in: [track("Let It Be", "Beatles")]))
    }

    func testDurationMismatchLowersScore() {
        let entry = TransferEntry(title: "Song", artist: "Band", duration: 180)
        let close = TransferMatcher.score(entry: entry, candidate: track("Song", "Band", duration: 181))
        let far = TransferMatcher.score(entry: entry, candidate: track("Song", "Band", duration: 600))
        XCTAssertGreaterThan(close.total, far.total)
    }

    func testTitleOnlyEntriesNeedExactTitle() {
        let entry = TransferEntry(title: "Never Gonna Give You Up", artist: "")
        XCTAssertNotNil(TransferMatcher.bestMatch(for: entry, in: [track("Never Gonna Give You Up", "Rick Astley")]))
        XCTAssertNil(TransferMatcher.bestMatch(for: entry, in: [track("Never Gonna Give You", "Rick Astley")]))
    }
}

final class LibraryTransferEngineTests: XCTestCase {
    private actor Counter {
        var queries: [String] = []
        func record(_ query: String) { queries.append(query) }
    }

    private func catalogTrack(_ title: String, _ artist: String) -> Track {
        Track(source: .jamendo, sourceID: title, title: title, artistName: artist, streamURL: URL(string: "https://example.com/\(title.count)"))
    }

    func testMatchesDeduplicatesAndResolves() async throws {
        let counter = Counter()
        let catalog = [catalogTrack("One More Time", "Daft Punk"), catalogTrack("Flickermood", "Forss")]
        let engine = LibraryTransferEngine(
            search: { query in
                await counter.record(query)
                return catalog
            },
            resolve: { entry in
                var copy = entry
                copy.title = "Flickermood"
                copy.artist = "Forss"
                return copy
            }
        )
        let playlists = [
            TransferPlaylist(name: "A", service: .spotify, entries: [
                TransferEntry(title: "One More Time", artist: "Daft Punk"),
                TransferEntry(title: "Unbekannt", artist: "Niemand")
            ]),
            TransferPlaylist(name: "B", service: .soundcloud, entries: [
                TransferEntry(title: "One More Time", artist: "Daft Punk"),
                TransferEntry(title: "", artist: "", link: URL(string: "https://soundcloud.com/forss/flickermood"))
            ])
        ]
        let resolved = await engine.resolveLinks(in: playlists)
        XCTAssertEqual(resolved[1].entries[1].title, "Flickermood")

        let results = try await engine.match(resolved)
        XCTAssertEqual(results.map(\.matchedCount), [1, 2])
        XCTAssertEqual(results[0].unmatchedEntries.map(\.title), ["Unbekannt"])
        let queries = await counter.queries
        XCTAssertEqual(queries.filter { $0 == "Daft Punk One More Time" }.count, 1, "Gleiche Titel werden nur einmal gesucht")
    }

    func testAbortsWhenSourcesFailRepeatedly() async {
        let engine = LibraryTransferEngine(
            search: { _ in throw KlangError.offline },
            resolve: { $0 },
            concurrency: 2
        )
        let entries = (0..<30).map { TransferEntry(title: "Song \($0)", artist: "Band") }
        do {
            _ = try await engine.match([TransferPlaylist(name: "X", service: .file, entries: entries)])
            XCTFail("Abbruch erwartet")
        } catch {
            XCTAssertNotEqual(KlangError(error), .cancelled)
        }
    }

    func testRematchFindsNewTracks() async throws {
        actor Toggle {
            var available = false
            func enable() { available = true }
        }
        let toggle = Toggle()
        let track = catalogTrack("Lied", "Band")
        let engine = LibraryTransferEngine(
            search: { _ in await toggle.available ? [track] : [] },
            resolve: { $0 }
        )
        let playlist = TransferPlaylist(name: "X", service: .file, entries: [TransferEntry(title: "Lied", artist: "Band")])
        let first = try await engine.match([playlist])
        XCTAssertEqual(first[0].matchedCount, 0)
        await toggle.enable()
        let second = try await engine.rematch(first)
        XCTAssertEqual(second[0].matchedCount, 1)
    }

    func testBoundedMapKeepsOrder() async {
        let output = await LibraryTransferEngine.boundedMap(Array(0..<20), limit: 3, transform: { value in
            try? await Task.sleep(nanoseconds: UInt64((20 - value) * 1_000_000))
            return value * 2
        }, onResult: { _, _, _ in true })
        XCTAssertEqual(output.compactMap { $0 }, (0..<20).map { $0 * 2 })
    }
}

final class SpotifyClientTests: XCTestCase {
    func testSHA256Vectors() {
        XCTAssertEqual(SHA256Digest.hexString(SHA256Digest.hash([])), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256Digest.hexString(SHA256Digest.hash(Array("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            SHA256Digest.hexString(SHA256Digest.hash(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
        // 64 Byte: Auffüllung erzeugt einen zweiten Block
        XCTAssertEqual(
            SHA256Digest.hexString(SHA256Digest.hash(Array(String(repeating: "a", count: 64).utf8))),
            "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb"
        )
    }

    func testPKCEMatchesRFC7636Example() {
        let pair = PKCEPair(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pair.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let generated = PKCEPair.generate()
        XCTAssertEqual(generated.verifier.count, 64)
        XCTAssertNotEqual(generated.verifier, PKCEPair.generate().verifier)
    }

    func testAuthorizationURL() throws {
        let client = SpotifyLibraryClient(clientID: "0123456789abcdef0123456789abcdef")
        let authorization = try client.makeAuthorization()
        let items = URLComponents(url: authorization.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(authorization.url.host, "accounts.spotify.com")
        XCTAssertEqual(value("response_type"), "code")
        XCTAssertEqual(value("redirect_uri"), "klang://spotify-callback")
        XCTAssertEqual(value("code_challenge_method"), "S256")
        XCTAssertEqual(value("code_challenge"), authorization.pkce.challenge)
        XCTAssertEqual(value("state"), authorization.state)
        XCTAssertEqual(value("scope"), "playlist-read-private playlist-read-collaborative user-library-read")
        XCTAssertTrue(SpotifyLibraryClient.isValidClientID("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(SpotifyLibraryClient.isValidClientID("kein-schluessel"))
    }

    func testCallbackValidation() async throws {
        let client = SpotifyLibraryClient(clientID: "0123456789abcdef0123456789abcdef")
        let authorization = try client.makeAuthorization()
        do {
            _ = try await client.completeAuthorization(
                callbackURL: URL(string: "klang://spotify-callback?code=abc&state=falsch")!,
                authorization: authorization
            )
            XCTFail("Falscher state muss abgelehnt werden")
        } catch {
            XCTAssertNotEqual(KlangError(error), .cancelled)
        }
        do {
            _ = try await client.completeAuthorization(
                callbackURL: URL(string: "klang://spotify-callback?error=access_denied&state=\(authorization.state)")!,
                authorization: authorization
            )
            XCTFail("Abbruch erwartet")
        } catch {
            XCTAssertEqual(KlangError(error), .cancelled)
        }
    }

    func testFormEncodingAndNextURLSafety() {
        let body = String(decoding: SpotifyLibraryClient.formEncoded([("redirect_uri", "klang://spotify-callback"), ("code", "a b+c")]), as: UTF8.self)
        XCTAssertEqual(body, "redirect_uri=klang%3A%2F%2Fspotify-callback&code=a%20b%2Bc")
        XCTAssertNotNil(SpotifyLibraryClient.nextURL("https://api.spotify.com/v1/me/tracks?offset=50&limit=50"))
        XCTAssertNil(SpotifyLibraryClient.nextURL("https://evil.example.com/v1/me/tracks"))
        XCTAssertNil(SpotifyLibraryClient.nextURL(nil))
    }

    func testDecodesOldAndNewItemFormats() throws {
        let json = """
        {"items":[
          {"added_at":"2024-01-01T00:00:00Z","track":{"type":"track","name":"Old Style","duration_ms":200000,"artists":[{"name":"A"},{"name":"B"}],"album":{"name":"LP"},"external_ids":{"isrc":"X1"}}},
          {"added_at":"2026-03-01T00:00:00Z","item":{"type":"track","name":"New Style","duration_ms":100000,"artists":[{"name":"C"}]}},
          {"added_at":"2026-03-01T00:00:00Z","item":{"type":"episode","name":"Podcast"}},
          null
        ],"next":null,"total":4}
        """
        let page = try JSONDecoder().decode(SpotifyLibraryClient.PagingDTO<SpotifyLibraryClient.ItemDTO>.self, from: Data(json.utf8))
        let entries = page.items!.unwrapped().compactMap { $0.content.flatMap(SpotifyLibraryClient.entry(from:)) }
        XCTAssertEqual(entries.map(\.title), ["Old Style", "New Style"])
        XCTAssertEqual(entries[0].artist, "A, B")
        XCTAssertEqual(entries[0].isrc, "X1")
        XCTAssertEqual(entries[1].duration, 100)

        let playlists = """
        {"items":[{"id":"p1","name":"Alt","owner":{"id":"me"},"tracks":{"total":12}},
                  {"id":"p2","name":"Neu","owner":{"id":"other"},"collaborative":false,"items":{"href":"x","total":7}}],"next":null}
        """
        let decoded = try JSONDecoder().decode(SpotifyLibraryClient.PagingDTO<SpotifyLibraryClient.PlaylistDTO>.self, from: Data(playlists.utf8))
        let items = decoded.items!.unwrapped()
        XCTAssertEqual(items.map { $0.items?.total ?? $0.tracks?.total }, [12, 7])
    }
}

final class LosslessAudioTests: XCTestCase {
    func testJamendoFLACDerivation() {
        let mp3 = URL(string: "https://prod-1.storage.jamendo.com/?trackid=350990&format=mp32")
        XCTAssertEqual(LosslessAudio.jamendoFLACURL(for: mp3)?.absoluteString, "https://prod-1.storage.jamendo.com/?trackid=350990&format=flac")
        XCTAssertEqual(LosslessAudio.jamendoFLACURL(for: URL(string: "https://mp3l.jamendo.com/?trackid=1&format=mp31&from=app"))?.absoluteString,
                       "https://mp3l.jamendo.com/?trackid=1&format=flac&from=app")
        XCTAssertNil(LosslessAudio.jamendoFLACURL(for: URL(string: "https://example.com/?trackid=1&format=mp32")))
        XCTAssertNil(LosslessAudio.jamendoFLACURL(for: URL(string: "https://prod-1.storage.jamendo.com/?trackid=1")))
        XCTAssertNil(LosslessAudio.jamendoFLACURL(for: nil))
    }

    func testLosslessDetection() {
        XCTAssertTrue(LosslessAudio.isLosslessFile(URL(string: "https://archive.org/download/x/track.FLAC")))
        XCTAssertFalse(LosslessAudio.isLosslessFile(URL(string: "https://archive.org/download/x/track.mp3")))
        XCTAssertTrue(LosslessAudio.isLosslessFileName("aufnahme.wav"))
        let track = Track(source: .local, sourceID: "1", title: "T", artistName: "A", localFileName: "lied.flac")
        XCTAssertTrue(track.hasLosslessSource)
        // Ältere gespeicherte Jamendo-Titel ohne eigenes Feld
        let legacy = Track(source: .jamendo, sourceID: "9", title: "T", artistName: "A",
                           streamURL: URL(string: "https://prod-1.storage.jamendo.com/?trackid=9&format=mp31"))
        XCTAssertEqual(legacy.resolvedLosslessURL?.absoluteString, "https://prod-1.storage.jamendo.com/?trackid=9&format=flac")
        let audius = Track(source: .audius, sourceID: "1", title: "T", artistName: "A", streamURL: URL(string: "https://example.com/a.mp3"))
        XCTAssertNil(audius.resolvedLosslessURL)
        XCTAssertFalse(audius.hasLosslessSource)
    }

    func testInternetArchiveOriginalFLACBecomesLosslessURL() throws {
        let json = """
        {"metadata":{"identifier":"gd77","title":"Live","creator":"Band"},
         "files":[
          {"name":"gd77d1t01.flac","format":"Flac","source":"original","title":"Opener"},
          {"name":"gd77d1t01.mp3","format":"VBR MP3","source":"derivative","original":"gd77d1t01.flac","title":"Opener","track":"1"},
          {"name":"gd77d1t02.shn","format":"Shorten","source":"original"},
          {"name":"gd77d1t02.mp3","format":"VBR MP3","source":"derivative","original":"gd77d1t02.shn","title":"Second","track":"2"}
         ]}
        """
        let envelope = try JSONDecoder().decode(ArchiveMetadataEnvelope.self, from: Data(json.utf8))
        let album = Album(source: .internetArchive, sourceID: "gd77", title: "Live", artistName: "Band")
        let tracks = InternetArchiveClient.playableTracks(from: envelope.files!.unwrapped(), identifier: "gd77", album: album)
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].streamURL?.absoluteString, "https://archive.org/download/gd77/gd77d1t01.mp3")
        XCTAssertEqual(tracks[0].losslessStreamURL?.absoluteString, "https://archive.org/download/gd77/gd77d1t01.flac")
        XCTAssertTrue(tracks[0].hasLosslessSource)
        XCTAssertNil(tracks[1].losslessStreamURL, "Shorten kann iOS nicht abspielen")
    }

    func testPrivateArchiveFilesAreIgnored() throws {
        let json = """
        {"metadata":{"identifier":"x","collection":["etree","stream_only"],"access-restricted-item":"true"},
         "files":[
          {"name":"t01.flac","format":"Flac","source":"original","private":"true"},
          {"name":"t01.mp3","format":"VBR MP3","source":"derivative","original":"t01.flac","title":"Eins"}
         ]}
        """
        let envelope = try JSONDecoder().decode(ArchiveMetadataEnvelope.self, from: Data(json.utf8))
        XCTAssertEqual(envelope.metadata?.isStreamOnly, true)
        let album = Album(source: .internetArchive, sourceID: "x", title: "Live", artistName: "Band")
        let tracks = InternetArchiveClient.playableTracks(from: envelope.files!.unwrapped(), identifier: "x", album: album, allowsDownload: false)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertNil(tracks[0].losslessStreamURL)
        XCTAssertFalse(tracks[0].isDownloadable)
    }

    func testTrackDecodingWithoutLosslessKeyStillWorks() throws {
        let track = Track(source: .jamendo, sourceID: "1", title: "Lied", artistName: "Band",
                          streamURL: URL(string: "https://prod-1.storage.jamendo.com/?trackid=1&format=mp32"),
                          losslessStreamURL: URL(string: "https://prod-1.storage.jamendo.com/?trackid=1&format=flac"))
        let data = try JSONEncoder().encode(track)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object["losslessStreamURL"])
        object["losslessStreamURL"] = nil
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Track.self, from: legacy)
        XCTAssertNil(decoded.losslessStreamURL)
        XCTAssertEqual(decoded.title, "Lied")
    }
}

final class ZipArchiveTests: XCTestCase {
    private func le16(_ value: Int) -> Data {
        var raw = UInt16(value).littleEndian
        return Data(bytes: &raw, count: 2)
    }

    private func le32(_ value: Int) -> Data {
        var raw = UInt32(value).littleEndian
        return Data(bytes: &raw, count: 4)
    }

    /// Minimaler ZIP-Schreiber für Testdaten (CRC wird vom Leser nicht geprüft).
    private func makeZip(_ files: [(name: String, data: Data, method: Int, size: Int)]) throws -> URL {
        var archive = Data()
        var central = Data()
        for file in files {
            let offset = archive.count
            let name = Data(file.name.utf8)
            archive += le32(0x0403_4B50) + le16(20) + le16(0x0800) + le16(file.method) + le16(0) + le16(0)
            archive += le32(0) + le32(file.data.count) + le32(file.size) + le16(name.count) + le16(0) + name + file.data
            central += le32(0x0201_4B50) + le16(20) + le16(20) + le16(0x0800) + le16(file.method) + le16(0) + le16(0)
            central += le32(0) + le32(file.data.count) + le32(file.size) + le16(name.count) + le16(0) + le16(0)
            central += le16(0) + le16(0) + le32(0) + le32(offset) + name
        }
        let centralOffset = archive.count
        archive += central
        archive += le32(0x0605_4B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
        archive += le32(central.count) + le32(centralOffset) + le16(0)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("klang-test-\(UUID().uuidString).zip")
        try archive.write(to: url)
        return url
    }

    func testReadsStoredEntriesAndFiltersIrrelevantFiles() throws {
        let playlist = Data(#"{"playlists":[{"name":"Roadtrip","items":[{"track":{"trackName":"Song","artistName":"Band","albumName":"LP"}}]}]}"#.utf8)
        let library = Data(#"{"tracks":[{"artist":"Band","album":"LP","track":"Lieblingslied"}]}"#.utf8)
        let userdata = Data(#"{"username":"x"}"#.utf8)
        let url = try makeZip([
            ("Spotify Account Data/", Data(), 0, 0),
            ("Spotify Account Data/Playlist1.json", playlist, 0, playlist.count),
            ("Spotify Account Data/YourLibrary.json", library, 0, library.count),
            ("Spotify Account Data/Userdata.json", userdata, 0, userdata.count),
            ("__MACOSX/Spotify Account Data/._Playlist1.json", Data([0, 1]), 0, 2)
        ])
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertTrue(ZipArchive.isZipFile(url))
        let archive = try ZipArchive(url: url)
        XCTAssertEqual(archive.entries.count, 5)
        XCTAssertEqual(try archive.data(for: archive.entries[1], inflater: nil), playlist)

        let result = TransferFileParser.parseArchive(archive, archiveName: "my_spotify_data.zip", service: .spotify, inflater: nil).finalized()
        XCTAssertEqual(result.playlists.map(\.name).sorted(), ["Lieblingssongs", "Roadtrip"])
        XCTAssertTrue(result.warnings.isEmpty, "\(result.warnings)")
    }

    func testDeflatedEntriesUseInflater() throws {
        let compressed = Data([1, 2, 3, 4])
        let url = try makeZip([("Takeout/YouTube and YouTube Music/playlists/Mix-videos.csv", compressed, 8, 64)])
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try ZipArchive(url: url)
        var received: (Data, Int)?
        let csv = Data("Video ID,Playlist Video Creation Timestamp\ndQw4w9WgXcQ,2024-01-01\n".utf8)
        let result = TransferFileParser.parseArchive(archive, archiveName: "takeout.zip", service: .youtubeMusic, inflater: { data, size in
            received = (data, size)
            return csv
        })
        XCTAssertEqual(received?.0, compressed)
        XCTAssertEqual(received?.1, 64)
        XCTAssertEqual(result.playlists.first?.name, "Mix")
        XCTAssertEqual(result.playlists.first?.entries.first?.youtubeVideoID, "dQw4w9WgXcQ")
    }

    func testRejectsNonZipFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("klang-test-\(UUID().uuidString).zip")
        try Data("keine zip-datei".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(ZipArchive.isZipFile(url))
        XCTAssertThrowsError(try ZipArchive(url: url))
    }

    func testRelevantImportPaths() {
        XCTAssertTrue(TransferFileParser.isRelevantImportPath("Takeout/YouTube and YouTube Music/playlists/Party-videos.csv"))
        XCTAssertTrue(TransferFileParser.isRelevantImportPath("Takeout/YouTube and YouTube Music/music (library and uploads)/music library songs.csv"))
        XCTAssertTrue(TransferFileParser.isRelevantImportPath("Takeout/YouTube and YouTube Music/history/watch-history.json"))
        XCTAssertFalse(TransferFileParser.isRelevantImportPath("Takeout/YouTube and YouTube Music/subscriptions/subscriptions.csv"))
        XCTAssertFalse(TransferFileParser.isRelevantImportPath("Takeout/YouTube and YouTube Music/playlists/playlists.csv"))
        XCTAssertFalse(TransferFileParser.isRelevantImportPath("Takeout/YouTube and YouTube Music/videos/videos.csv"))
        XCTAssertTrue(TransferFileParser.isRelevantImportPath("Spotify Extended Streaming History/Streaming_History_Audio_2023.json"))
        XCTAssertFalse(TransferFileParser.isRelevantImportPath("Spotify Account Data/Inferences.json"))
        XCTAssertTrue(TransferFileParser.isRelevantImportPath("exportify/road_trip.csv"))
        XCTAssertFalse(TransferFileParser.isRelevantImportPath("Spotify Account Data/Read Me First.pdf"))
    }
}
