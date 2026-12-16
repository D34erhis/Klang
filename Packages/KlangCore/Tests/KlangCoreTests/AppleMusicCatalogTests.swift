import XCTest
@testable import KlangCore

/// Apple-Music-Katalog (iTunes-Such-API): Abbildung, Diskografie-Filter, Anfrage-Budget
/// und der Abschnitt der Warteschlange, den die Musik-App von Apple abspielt.
final class AppleMusicCatalogTests: XCTestCase {
    private func decode(_ json: String) throws -> [ITunesItemDTO] {
        try JSONDecoder().decode(ITunesResponseDTO.self, from: Data(json.utf8)).results?.unwrapped() ?? []
    }

    private let cover = "https://is1-ssl.mzstatic.com/image/thumb/Music125/v4/0a/0b/31/0a0b31cc/10UMGIM30072.rgb.jpg"

    // MARK: - Album mit Titeln

    func testAlbumLookupMapsTracksInDiscOrderAndSkipsPurchaseOnlyTitles() throws {
        let json = """
        {"resultCount":4,"results":[
          {"wrapperType":"collection","collectionType":"Album","artistId":2715720,"collectionId":1440742903,"artistName":"Kanye West",
           "collectionName":"My Beautiful Dark Twisted Fantasy","collectionViewUrl":"https://music.apple.com/de/album/my-beautiful-dark-twisted-fantasy/1440742903?uo=4",
           "artworkUrl100":"\(cover)/100x100bb.jpg","collectionExplicitness":"explicit","trackCount":15,
           "releaseDate":"2010-11-22T08:00:00Z","primaryGenreName":"Hip-Hop/Rap","copyright":"℗ 2010 UMG Recordings, Inc."},
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":1440742903,"trackId":1440742905,"artistName":"Kanye West",
           "collectionName":"My Beautiful Dark Twisted Fantasy","trackName":"Gorgeous (feat. Kid Cudi & Raekwon)",
           "trackViewUrl":"https://music.apple.com/de/album/gorgeous/1440742903?i=1440742905&uo=4","artworkUrl100":"\(cover)/100x100bb.jpg",
           "trackExplicitness":"explicit","trackNumber":2,"discNumber":1,"discCount":2,"trackTimeMillis":357653,
           "releaseDate":"2010-11-22T08:00:00Z","primaryGenreName":"Hip-Hop/Rap","isStreamable":true},
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":1440742903,"trackId":1440742904,"artistName":"Kanye West",
           "collectionName":"My Beautiful Dark Twisted Fantasy","trackName":"Dark Fantasy","artworkUrl100":"\(cover)/100x100bb.jpg",
           "trackExplicitness":"explicit","trackNumber":1,"discNumber":1,"discCount":2,"trackTimeMillis":280787,"isStreamable":true},
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":1440742903,"trackId":1440743022,"artistName":"Kanye West",
           "collectionName":"My Beautiful Dark Twisted Fantasy","trackName":"See Me Now [Bonus Track]",
           "trackNumber":1,"discNumber":2,"discCount":2,"trackTimeMillis":363867,"isStreamable":false},
          {"wrapperType":"track","kind":"music-video","trackId":99,"trackName":"Runaway (Video)"}
        ]}
        """
        let items = try decode(json)
        let album = try XCTUnwrap(items.first.flatMap { AppleMusicCatalogClient.mapAlbumCandidate($0)?.album })
        XCTAssertEqual(album.id, "appleMusic:1440742903")
        XCTAssertEqual(album.source, .appleMusic)
        XCTAssertEqual(album.title, "My Beautiful Dark Twisted Fantasy")
        XCTAssertEqual(album.artistID, "appleMusic:2715720")
        XCTAssertEqual(album.kind, .album)
        XCTAssertEqual(album.year, 2010)
        XCTAssertEqual(album.notes, "℗ 2010 UMG Recordings, Inc.")
        XCTAssertEqual(album.permalink?.absoluteString, "https://music.apple.com/de/album/my-beautiful-dark-twisted-fantasy/1440742903")
        XCTAssertEqual(album.artwork?.small?.absoluteString, "\(cover)/200x200bb.jpg")
        XCTAssertEqual(album.artwork?.medium?.absoluteString, "\(cover)/600x600bb.jpg")
        XCTAssertEqual(album.artwork?.large?.absoluteString, "\(cover)/1200x1200bb.jpg")

        let tracks = items.compactMap { AppleMusicCatalogClient.mapTrack($0, fallbackAlbum: album) }
        XCTAssertEqual(tracks.map(\.title), ["Gorgeous (feat. Kid Cudi & Raekwon)", "Dark Fantasy"], "Kauf-Bonustitel und Videos fallen weg")
        let first = try XCTUnwrap(tracks.last)
        XCTAssertEqual(first.id, "appleMusic:1440742904")
        XCTAssertEqual(first.sourceID, "1440742904", "Store-ID für die Wiedergabe")
        XCTAssertTrue(first.isAppleMusic)
        XCTAssertTrue(first.hasPlaybackSource)
        XCTAssertNil(first.streamURL, "Keine eigene Audio-Adresse: Apple Music spielt die Musik-App ab")
        XCTAssertFalse(first.isDownloadable)
        XCTAssertTrue(first.isExplicit)
        XCTAssertEqual(first.duration ?? 0, 280.787, accuracy: 0.001)
        XCTAssertEqual(first.albumID, "appleMusic:1440742903")
        XCTAssertEqual(first.artistID, "appleMusic:2715720")
        XCTAssertEqual(first.extraInfo[AppleMusicCatalogClient.discKey], "1")
        XCTAssertEqual(tracks.first?.permalink?.absoluteString, "https://music.apple.com/de/album/gorgeous/1440742903?i=1440742905")
    }

    func testMultiAlbumLookupGroupsTracksByAlbum() throws {
        let json = """
        {"resultCount":6,"results":[
          \(collection(1440873068, "Yeezus", tracks: 10, date: "2013-06-18")),
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":1440873068,"trackId":11,"artistName":"Kanye West",
           "collectionName":"Yeezus","trackName":"Black Skinhead","trackNumber":2,"discNumber":1,"discCount":1,"isStreamable":true},
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":1440873068,"trackId":10,"artistName":"Kanye West",
           "collectionName":"Yeezus","trackName":"On Sight","trackNumber":1,"discNumber":1,"discCount":1,"isStreamable":true},
          \(collection(1440742903, "My Beautiful Dark Twisted Fantasy", tracks: 13, date: "2010-11-22")),
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":1440742903,"trackId":20,"artistName":"Kanye West",
           "collectionName":"My Beautiful Dark Twisted Fantasy","trackName":"Dark Fantasy","trackNumber":1,"discNumber":1,"discCount":1,"isStreamable":true},
          {"wrapperType":"track","kind":"song","artistId":2715720,"collectionId":999,"trackId":30,"artistName":"Kanye West",
           "collectionName":"Unbekannt","trackName":"Ohne Album","trackNumber":1,"isStreamable":true}
        ]}
        """
        let details = AppleMusicCatalogClient.albumDetails(from: try decode(json))
        XCTAssertEqual(details.map(\.album.title), ["Yeezus", "My Beautiful Dark Twisted Fantasy"])
        XCTAssertEqual(details.first?.tracks.map(\.title), ["On Sight", "Black Skinhead"], "nach Titelnummer sortiert")
        XCTAssertEqual(details.first?.album.trackCount, 2, "zählt die streambaren Titel")
        XCTAssertEqual(details.last?.tracks.map(\.title), ["Dark Fantasy"])
        XCTAssertEqual(details.last?.tracks.first?.albumID, "appleMusic:1440742903")
        XCTAssertTrue(details.allSatisfy { detail in detail.tracks.allSatisfy { $0.albumID == detail.album.id } }, "Titel ohne angefragtes Album fallen weg")
    }

    // MARK: - Diskografie

    private func collection(
        _ id: Int, _ title: String, artist: String = "Kanye West", artistID: Int = 2715720,
        explicitness: String = "explicit", tracks: Int = 12, date: String
    ) -> String {
        """
        {"wrapperType":"collection","collectionType":"Album","artistId":\(artistID),"collectionId":\(id),"artistName":"\(artist)",
         "collectionName":"\(title)","collectionExplicitness":"\(explicitness)","trackCount":\(tracks),"releaseDate":"\(date)T07:00:00Z",
         "artworkUrl100":"https://is1-ssl.mzstatic.com/image/thumb/x/\(id).jpg/100x100bb.jpg"}
        """
    }

    func testDiscographyKeepsOwnAndSharedReleasesAndDropsDuplicates() throws {
        let rows = [
            #"{"wrapperType":"artist","artistType":"Artist","artistName":"Kanye West","artistId":2715720,"artistLinkUrl":"https://music.apple.com/de/artist/kanye-west/2715720?uo=4"}"#,
            collection(1412872568, "The College Dropout", tracks: 21, date: "2004-02-10"),
            collection(1437467864, "The College Dropout", explicitness: "cleaned", tracks: 21, date: "2004-02-10"),
            collection(1442845779, "Graduation", explicitness: "cleaned", tracks: 14, date: "2007-01-01"),
            collection(1451901307, "Graduation", tracks: 14, date: "2007-09-11"),
            collection(1442493527, "Late Orchestration - Live at Abbey Road Studios", tracks: 13, date: "2006-01-01"),
            collection(1440742903, "My Beautiful Dark Twisted Fantasy", tracks: 15, date: "2010-11-22"),
            collection(1443160553, "My Beautiful Dark Twisted Fantasy", explicitness: "cleaned", tracks: 15, date: "2010-01-01"),
            collection(1445865909, "My Beautiful Dark Twisted Fantasy (Deluxe Edition)", explicitness: "cleaned", tracks: 16, date: "2010-01-01"),
            collection(1440848092, "Watch the Throne", artist: "JAŸ-Z & Kanye West", artistID: 1352449404, tracks: 13, date: "2011-08-08"),
            collection(1442227821, "Watch the Throne", artist: "JAŸ-Z & Kanye West", artistID: 1352449404, explicitness: "cleaned", tracks: 13, date: "2011-08-08"),
            collection(1440873068, "Yeezus", tracks: 10, date: "2013-06-18"),
            collection(1396710872, "KIDS SEE GHOSTS", artist: "KIDS SEE GHOSTS, Kanye West & Kid Cudi", artistID: 1396520066, tracks: 7, date: "2018-06-08"),
            collection(1760997037, "VULTURES 1", artist: "¥$, Kanye West & Ty Dolla $ign", artistID: 1718573158, tracks: 15, date: "2024-02-10"),
            collection(1888803237, "BULLY", tracks: 4, date: "2026-03-27"),
            collection(1888707282, "BULLY", tracks: 18, date: "2026-03-28"),
            collection(6782267796, "BULLY - DELUXE", tracks: 32, date: "2026-06-19"),
            collection(1444328240, "Runaway (feat. Pusha T) - Single", tracks: 1, date: "2010-10-04"),
            collection(1444315280, "All Falls Down - EP", tracks: 4, date: "2004-01-01"),
            collection(1818888557, "DONDA 2", artist: "Ye", artistID: 1714710847, tracks: 21, date: "2025-04-29"),
            collection(201252279, "Wouldn't You Like to Ride", artist: "Malik Yusef", artistID: 43040804, tracks: 16, date: "2005-06-13"),
            collection(1349339781, "American Boy (feat. Kanye West) - Single", artist: "Estelle", artistID: 27060010, tracks: 1, date: "2008-03-31")
        ]
        let items = try decode(#"{"resultCount":22,"results":["# + rows.joined(separator: ",") + "]}")
        let albums = AppleMusicCatalogClient.discography(from: items, artistID: "2715720", artistName: "Kanye West")

        XCTAssertEqual(albums.map(\.sourceID), [
            "6782267796", // BULLY - DELUXE
            "1888707282", // BULLY (vollständige Fassung statt 4-Titel-Vorab)
            "1760997037", // VULTURES 1 (gemeinsames Album)
            "1396710872", // KIDS SEE GHOSTS
            "1440873068", // Yeezus
            "1440848092", // Watch the Throne (explicit)
            "1440742903", // MBDTF (explicit)
            "1444328240", // Runaway – Single
            "1445865909", // MBDTF Deluxe (nur clean vorhanden)
            "1451901307", // Graduation (explicit)
            "1442493527", // Late Orchestration (live)
            "1412872568", // The College Dropout (explicit)
            "1444315280"  // All Falls Down – EP
        ])
        let byID = Dictionary(uniqueKeysWithValues: albums.map { ($0.sourceID, $0) })
        XCTAssertEqual(byID["1442493527"]?.kind, .live)
        XCTAssertEqual(byID["1444328240"]?.kind, .single)
        XCTAssertEqual(byID["1444328240"]?.title, "Runaway (feat. Pusha T)")
        XCTAssertEqual(byID["1444315280"]?.kind, .ep)
        XCTAssertEqual(byID["1444315280"]?.title, "All Falls Down")
        XCTAssertNil(byID["1818888557"], "Alben unter dem Namen „Ye“ gehören zur Künstlerseite „Ye“")
        XCTAssertNil(byID["201252279"], "Fremde Alben mit Gastbeitrag fallen weg")
        XCTAssertNil(byID["1349339781"], "Gastauftritte auf fremden Singles fallen weg")

        let artist = try XCTUnwrap(items.first.flatMap(AppleMusicCatalogClient.mapArtist))
        XCTAssertEqual(artist.id, "appleMusic:2715720")
        XCTAssertEqual(artist.permalink?.absoluteString, "https://music.apple.com/de/artist/kanye-west/2715720")
        let image = AppleMusicCatalogClient.representativeArtwork(albums: albums, tracks: [])
        XCTAssertEqual(image?.medium?.absoluteString, "https://is1-ssl.mzstatic.com/image/thumb/x/6782267796.jpg/600x600bb.jpg")
    }

    func testShortArtistNamesMatchWholeWordsOnly() throws {
        let rows = [
            collection(1818888557, "DONDA 2", artist: "Ye", artistID: 1714710847, tracks: 21, date: "2025-04-29"),
            collection(1888707282, "BULLY", tracks: 18, date: "2026-03-28"),
            collection(1815824959, "ALIVE - Single", artist: "Ye & YoungBoy Never Broke Again", artistID: 99, tracks: 1, date: "2025-05-01")
        ]
        let items = try decode(#"{"results":["# + rows.joined(separator: ",") + "]}")
        let albums = AppleMusicCatalogClient.discography(from: items, artistID: "1714710847", artistName: "Ye")
        XCTAssertEqual(albums.map(\.sourceID), ["1815824959", "1818888557"], "„Kanye West“ enthält „ye“ nur als Wortteil")
        XCTAssertTrue("JAŸ-Z & Kanye West".containsWords(of: "Kanye West"))
        XCTAssertTrue("Kanye West & Travis Scott".containsWords(of: "kanye west"))
        XCTAssertFalse("Kanye West".containsWords(of: "Ye"))
        XCTAssertFalse("West Kanye".containsWords(of: "Kanye West"), "Reihenfolge zählt")
        XCTAssertFalse("Kanye".containsWords(of: ""))
    }

    func testSearchAlbumsPreferExplicitOriginal() throws {
        let rows = [
            collection(1442227821, "Watch the Throne", artist: "JAŸ-Z & Kanye West", artistID: 1352449404, explicitness: "cleaned", tracks: 13, date: "2011-08-08"),
            collection(1440848092, "Watch the Throne", artist: "JAŸ-Z & Kanye West", artistID: 1352449404, tracks: 13, date: "2011-08-08"),
            collection(1440845249, "Watch the Throne (Deluxe)", artist: "JAŸ-Z & Kanye West", artistID: 1352449404, tracks: 17, date: "2011-08-08"),
            collection(1440766278, "Watch the Throne (Deluxe Version)", artist: "JAŸ-Z & Kanye West", artistID: 1352449404, explicitness: "cleaned", tracks: 17, date: "2011-08-08")
        ]
        let items = try decode(#"{"results":["# + rows.joined(separator: ",") + "]}")
        let albums = AppleMusicCatalogClient.deduplicatedAlbums(items.compactMap(AppleMusicCatalogClient.mapAlbumCandidate))
        XCTAssertEqual(albums.map(\.sourceID), ["1440848092", "1440845249"])
    }

    func testArtistArtworkComesFromFoundAlbums() {
        let artist = Artist(source: .appleMusic, sourceID: "2715720", name: "Kanye West")
        let album = Album(
            source: .appleMusic, sourceID: "1", title: "Yeezus", artistName: "Kanye West", artistID: "appleMusic:2715720",
            artwork: Artwork(single: URL(string: "https://x/1.jpg")), releaseDate: Date(timeIntervalSince1970: 1_000)
        )
        let other = Artist(source: .audius, sourceID: "a", name: "Kanye West Fan")
        let result = AppleMusicCatalogClient.attachingArtwork(to: [artist, other], albums: [album], tracks: [])
        XCTAssertEqual(result.first?.artwork?.best?.absoluteString, "https://x/1.jpg")
        XCTAssertNil(result.last?.artwork)
    }

    func testCountryCodeAndLinks() {
        XCTAssertEqual(AppleMusicCatalogClient.normalizedCountry("DE"), "de")
        XCTAssertEqual(AppleMusicCatalogClient.normalizedCountry(" us "), "us")
        XCTAssertEqual(AppleMusicCatalogClient.normalizedCountry("deu"), "de")
        XCTAssertEqual(AppleMusicCatalogClient.normalizedCountry(nil), "de")
        XCTAssertEqual(
            AppleMusicCatalogClient.cleanLink("https://music.apple.com/de/album/yeezus/1440873068?i=1440873069&uo=4")?.absoluteString,
            "https://music.apple.com/de/album/yeezus/1440873068?i=1440873069"
        )
        XCTAssertNil(AppleMusicCatalogClient.artwork(from: "kein link"))
        XCTAssertEqual(
            AppleMusicCatalogClient.artwork(from: "http://is1.mzstatic.com/a/b.jpg/100x100bb.jpg")?.large?.absoluteString,
            "https://is1.mzstatic.com/a/b.jpg/1200x1200bb.jpg"
        )
    }

    func testAppleMusicResultsRankAheadOfUploadsWithSameText() {
        let upload = Track(source: .audius, sourceID: "u", title: "Stronger", artistName: "Kanye West")
        let official = Track(source: .appleMusic, sourceID: "1", title: "Stronger", artistName: "Kanye West")
        let ranked = SearchRanker.sortTracks([upload, official], query: "stronger", order: .relevance)
        XCTAssertEqual(ranked.first?.source, .audius, "Gleicher Titel und Künstler: Duplikat wird zusammengefasst, das erste gewinnt")
        let separate = Track(source: .appleMusic, sourceID: "2", title: "Stronger (Live)", artistName: "Kanye West")
        let rankedSeparate = SearchRanker.sortTracks([upload, separate], query: "stronger", order: .relevance)
        XCTAssertEqual(rankedSeparate.count, 2)
        XCTAssertGreaterThan(
            SearchRanker.score(official, query: "stronger"),
            SearchRanker.score(upload, query: "stronger")
        )
    }

    // MARK: - Anfrage-Budget

    func testRequestBudgetFailsFastOrWaits() async throws {
        let budget = RequestBudget(limit: 2, window: 0.4)
        try await budget.take(maxWait: 0)
        try await budget.take(maxWait: 0)
        do {
            try await budget.take(maxWait: 0)
            XCTFail("Die dritte Anfrage im Fenster muss scheitern")
        } catch {
            XCTAssertEqual(error as? KlangError, .rateLimited)
        }
        let start = Date()
        try await budget.take(maxWait: 2)
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.2, "Wartet, bis ein Platz frei wird")
        let remaining = await budget.remaining()
        XCTAssertEqual(remaining, 1, "Die beiden alten Anfragen sind aus dem Fenster gefallen")
    }

    // MARK: - Abschnitt für die Musik-App

    private func mixedTracks() -> [Track] {
        [
            Track(source: .audius, sourceID: "a0", title: "Frei 0", artistName: "X"),
            Track(source: .appleMusic, sourceID: "100", title: "Apple 1", artistName: "Y"),
            Track(source: .appleMusic, sourceID: "101", title: "Apple 2", artistName: "Y"),
            Track(source: .appleMusic, sourceID: "102", title: "Apple 3", artistName: "Y"),
            Track(source: .audius, sourceID: "a1", title: "Frei 1", artistName: "X"),
            Track(source: .appleMusic, sourceID: "103", title: "Apple 4", artistName: "Y")
        ]
    }

    func testContiguousRunStopsAtOtherSources() throws {
        var queue = PlaybackQueue()
        queue.start(with: mixedTracks(), startIndex: 2)
        let run = try XCTUnwrap(queue.contiguousRun(where: \.isAppleMusic))
        XCTAssertEqual(run.entries.map(\.track.sourceID), ["100", "101", "102"])
        XCTAssertEqual(run.currentIndex, 1)
        XCTAssertEqual(run.current?.id, queue.current?.id)
        XCTAssertFalse(queue.runCoversWholeQueue(run))

        let ending = try XCTUnwrap(queue.contiguousRun(includeUpcoming: false, where: \.isAppleMusic))
        XCTAssertEqual(ending.entries.map(\.track.sourceID), ["100", "101"], "Schlaf-Timer: nach dem aktuellen Titel Schluss")

        queue.start(with: mixedTracks(), startIndex: 0)
        XCTAssertNil(queue.contiguousRun(where: \.isAppleMusic), "Aktueller Titel ist kein Apple-Music-Titel")
    }

    func testRunIncludesUserQueueAndCoversWholeAlbum() throws {
        var queue = PlaybackQueue()
        let album = Array(mixedTracks()[1...3])
        queue.start(with: album, startIndex: 0)
        let whole = try XCTUnwrap(queue.contiguousRun(where: \.isAppleMusic))
        XCTAssertTrue(queue.runCoversWholeQueue(whole))

        queue.playNext([Track(source: .appleMusic, sourceID: "200", title: "Als Nächstes", artistName: "Z")])
        let run = try XCTUnwrap(queue.contiguousRun(where: \.isAppleMusic))
        XCTAssertEqual(run.entries.map(\.track.sourceID), ["100", "200", "101", "102"])
        XCTAssertFalse(queue.runCoversWholeQueue(run))

        // Nach dem Wechsel auf den eingeschobenen Titel bleibt der Abschnitt derselbe.
        XCTAssertTrue(queue.moveCurrent(toEntryID: run.entries[1].id))
        XCTAssertEqual(queue.current?.track.sourceID, "200")
        let after = try XCTUnwrap(queue.contiguousRun(where: \.isAppleMusic))
        XCTAssertTrue(after.hasSameEntries(as: run))
        XCTAssertEqual(after.currentIndex, 1)
        XCTAssertEqual(queue.previousEntries.map(\.track.sourceID), ["100"])
    }

    func testMoveCurrentForwardAndBack() throws {
        var queue = PlaybackQueue()
        queue.start(with: mixedTracks(), startIndex: 1)
        let run = try XCTUnwrap(queue.contiguousRun(where: \.isAppleMusic))
        XCTAssertTrue(queue.moveCurrent(toEntryID: run.entries[2].id), "Zwei Titel vorwärts (Musik-App lief im Hintergrund weiter)")
        XCTAssertEqual(queue.current?.track.sourceID, "102")
        XCTAssertEqual(queue.history.map(\.track.sourceID).suffix(2), ["100", "101"])
        XCTAssertTrue(queue.moveCurrent(toEntryID: run.entries[0].id), "Zurück auf dem Sperrbildschirm")
        XCTAssertEqual(queue.current?.track.sourceID, "100")
        let unknown = UUID()
        let before = queue
        XCTAssertFalse(queue.moveCurrent(toEntryID: unknown))
        XCTAssertEqual(queue, before, "Unbekannter Eintrag ändert nichts")
    }

    func testStandardEditionsDropDeluxeDuplicates() throws {
        func album(_ id: String, _ title: String, kind: AlbumKind = .album, artist: String = "Kanye West") -> Album {
            Album(source: .appleMusic, sourceID: id, title: title, artistName: artist, kind: kind)
        }
        let albums = [
            album("1", "BULLY - DELUXE"), album("2", "BULLY"),
            album("3", "Donda"), album("4", "Donda (Deluxe)"),
            album("5", "My Beautiful Dark Twisted Fantasy (Deluxe Edition)"), album("6", "My Beautiful Dark Twisted Fantasy"),
            album("7", "808s & Heartbreak (Exclusive Edition)"),
            album("8", "Late Orchestration - Live at Abbey Road Studios", kind: .live),
            album("9", "Runaway", kind: .single),
            album("10", "Only Deluxe (Deluxe)")
        ]
        XCTAssertEqual(AppleMusicCatalogClient.standardEditions(albums).map(\.sourceID), ["2", "3", "6", "7", "10"])
    }

    func testRunTrimsDuplicateStartAndFindsSleepTimerEnd() throws {
        let tracks = [("1", 100.0), ("2", 200.0), ("1", 150.0), ("3", 300.0)].map {
            Track(source: .appleMusic, sourceID: $0.0, title: $0.0, artistName: "Y", duration: $0.1)
        }
        let run = ExternalPlayerRun(entries: tracks.map { QueueEntry(track: $0) }, currentIndex: 2)
        let trimmed = run.trimmedForUniqueStart()
        XCTAssertEqual(trimmed.entries.map(\.track.sourceID), ["2", "1", "3"], "Die Musik-App würde sonst beim ersten „1“ starten")
        XCTAssertEqual(trimmed.currentIndex, 1)
        XCTAssertEqual(trimmed.current?.id, run.current?.id)

        // Aktueller Titel (150 s) steht bei 50 s: noch 100 s, danach 150 s in den nächsten Titel.
        let end = try XCTUnwrap(trimmed.endPoint(after: 250, currentTime: 50))
        XCTAssertEqual(end.index, 2)
        XCTAssertEqual(end.time, 150, accuracy: 0.001)
        let short = try XCTUnwrap(trimmed.endPoint(after: 30, currentTime: 50))
        XCTAssertEqual(short.index, 1)
        XCTAssertEqual(short.time, 80, accuracy: 0.001)
        XCTAssertNil(trimmed.endPoint(after: 1_000, currentTime: 50), "Abschnitt endet vor dem Timer")
        XCTAssertEqual(trimmed.truncated(after: 1).entries.map(\.track.sourceID), ["2", "1"])
        XCTAssertEqual(run.truncated(after: 1).entries.count, 4, "Nicht vor dem aktuellen Titel kürzen")
    }

    func testIndexOfPlayingHandlesDuplicatesAndStaleIndex() {
        let tracks = ["1", "2", "1", "3"].map { Track(source: .appleMusic, sourceID: $0, title: $0, artistName: "Y") }
        let run = ExternalPlayerRun(entries: tracks.map { QueueEntry(track: $0) }, currentIndex: 1)
        XCTAssertEqual(run.indexOfPlaying(sourceID: "1", reportedIndex: 2, expectedIndex: 1), 2)
        XCTAssertEqual(run.indexOfPlaying(sourceID: "1", reportedIndex: nil, expectedIndex: 1), 0)
        XCTAssertEqual(run.indexOfPlaying(sourceID: "1", reportedIndex: 7, expectedIndex: 3), 2)
        XCTAssertEqual(run.indexOfPlaying(sourceID: "3", reportedIndex: 0, expectedIndex: 0), 3)
        XCTAssertNil(run.indexOfPlaying(sourceID: "9", reportedIndex: 1, expectedIndex: 1))
    }

    func testIndexOfPlayingAcceptsSubstituteVersionWithSameTitle() {
        let titles = ["Dark Fantasy", "Runaway (feat. Pusha T)", "Lost in the World"]
        let tracks = titles.enumerated().map { Track(source: .appleMusic, sourceID: "\($0.offset)", title: $0.element, artistName: "Kanye West") }
        let run = ExternalPlayerRun(entries: tracks.map { QueueEntry(track: $0) }, currentIndex: 0)
        // Andere Store-ID (Ersatzfassung), aber gleiche Position und gleicher Titel.
        XCTAssertEqual(run.indexOfPlaying(sourceID: "999", title: "Runaway", reportedIndex: 1, expectedIndex: 0), 1)
        XCTAssertEqual(run.indexOfPlaying(sourceID: nil, title: "DARK FANTASY", reportedIndex: 0, expectedIndex: 0), 0)
        // Fremder Titel an derselben Position gehört nicht zum Abschnitt.
        XCTAssertNil(run.indexOfPlaying(sourceID: "999", title: "Blinding Lights", reportedIndex: 1, expectedIndex: 0))
        XCTAssertNil(run.indexOfPlaying(sourceID: "999", title: "Runaway", reportedIndex: nil, expectedIndex: 0))
        XCTAssertNil(run.indexOfPlaying(sourceID: "999", title: "Lost", reportedIndex: 2, expectedIndex: 0), "nur ganze Wörter als Anfang")
        XCTAssertFalse(ExternalPlayerRun.isSameTitle("Run", "Runaway"))
    }
}
