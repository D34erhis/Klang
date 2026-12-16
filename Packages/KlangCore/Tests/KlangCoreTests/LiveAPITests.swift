import XCTest
@testable import KlangCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Integrationstests gegen die echten APIs.
/// Aktivieren mit `KLANG_LIVE_TESTS=1 swift test`.
final class LiveAPITests: XCTestCase {
    private var catalog: MusicCatalog!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KLANG_LIVE_TESTS"] == "1", "Live-Tests deaktiviert")
        catalog = MusicCatalog()
    }

    /// Prüft, ob eine Stream-URL tatsächlich Audio liefert (lädt nur die ersten Bytes).
    private func assertAudioStream(_ url: URL?, file: StaticString = #filePath, line: UInt = #line) async throws {
        let url = try XCTUnwrap(url, file: file, line: line)
        var request = URLRequest(url: url)
        request.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
        request.setValue(HTTPClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse, file: file, line: line)
        XCTAssertTrue((200..<300).contains(http.statusCode), "HTTP \(http.statusCode) für \(url)", file: file, line: line)
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        XCTAssertTrue(type.contains("audio") || type.contains("mpeg") || type.contains("octet-stream"), "Content-Type \(type) für \(url)", file: file, line: line)
        XCTAssertGreaterThan(data.count, 100, file: file, line: line)
    }

    /// Apple-Music-Katalog über die iTunes-Suche: Kanye West mit allen Studioalben.
    func testAppleMusicCatalogFindsKanyeWestAlbums() async throws {
        let options = SearchOptions(sources: [.appleMusic], category: .all, sort: .relevance)
        let results = await catalog.search("Kanye West", options: options)
        XCTAssertTrue(results.failedSources.isEmpty, "Fehler: \(results.failedSources)")
        let artist = try XCTUnwrap(results.artists.first { $0.sourceID == "2715720" })
        XCTAssertNotNil(artist.artwork, "Künstlerbild aus den gefundenen Alben")
        XCTAssertFalse(results.tracks.isEmpty)
        XCTAssertTrue(results.tracks.allSatisfy { $0.isAppleMusic && $0.streamURL == nil })

        let detail = try await catalog.artistDetail(for: artist)
        let titles = Set(detail.albums.filter { $0.kind == .album }.map { $0.title.lowercased() })
        for expected in ["my beautiful dark twisted fantasy", "yeezus", "graduation", "the life of pablo", "donda", "watch the throne"] {
            XCTAssertTrue(titles.contains(expected), "\(expected) fehlt in \(titles.sorted())")
        }
        XCTAssertFalse(detail.topTracks.isEmpty)

        let mbdtf = try XCTUnwrap(detail.albums.first { $0.title == "My Beautiful Dark Twisted Fantasy" })
        let album = try await catalog.albumDetail(for: mbdtf)
        XCTAssertGreaterThanOrEqual(album.tracks.count, 13)
        XCTAssertEqual(album.tracks.first?.title, "Dark Fantasy")
        XCTAssertTrue(album.tracks.allSatisfy { Int($0.sourceID) != nil }, "Store-IDs für die Musik-App")
    }

    /// Wie die einmalige Übernahme in die Mediathek: alle Studioalben von Kanye West bzw. „Ye“ samt Titeln.
    func testKanyeWestStudioAlbumsLoadWithTracksInOneLookup() async throws {
        var albums = try await catalog.appleMusicAlbums(artistID: "2715720")
        albums += (try? await catalog.appleMusicAlbums(artistID: "1714710847")) ?? []
        let selected = AppleMusicCatalogClient.standardEditions(albums.uniqued(by: \.id))
        let titles = selected.map { $0.title.lowercased() }
        for expected in ["the college dropout", "late registration", "graduation", "my beautiful dark twisted fantasy",
                         "watch the throne", "yeezus", "the life of pablo", "ye", "kids see ghosts", "jesus is king",
                         "donda", "donda 2", "vultures 1", "vultures 2"] {
            XCTAssertTrue(titles.contains(expected), "\(expected) fehlt in \(titles)")
        }
        XCTAssertFalse(titles.contains { $0.contains("deluxe") && titles.contains($0.replacingOccurrences(of: " (deluxe)", with: "")) })
        XCTAssertEqual(Set(titles).count, titles.count, "keine doppelten Ausgaben")

        let details = try await catalog.appleMusicAlbumDetails(ids: selected.map(\.sourceID))
        XCTAssertEqual(details.count, selected.count)
        XCTAssertTrue(details.allSatisfy { !$0.tracks.isEmpty }, "jedes Album mit Titeln")
        let yeezus = try XCTUnwrap(details.first { $0.album.title == "Yeezus" })
        XCTAssertEqual(yeezus.tracks.first?.title, "On Sight")
    }

    func testAudiusTrendingSearchAndStream() async throws {
        let trending = try await catalog.trendingTracks(limit: 10)
        XCTAssertGreaterThanOrEqual(trending.count, 5)
        XCTAssertTrue(trending.allSatisfy { $0.artwork != nil && $0.streamURL != nil })
        try await assertAudioStream(trending.first?.streamURL)

        let results = try await catalog.audius.searchTracks(query: "lofi", limit: 5)
        XCTAssertFalse(results.isEmpty)
        let artists = try await catalog.audius.searchArtists(query: "lofi", limit: 5)
        XCTAssertFalse(artists.isEmpty)
    }

    func testAudiusArtistAlbumPlaylistDetail() async throws {
        let trending = try await catalog.trendingTracks(limit: 5)
        let track = try XCTUnwrap(trending.first)
        let detail = try await catalog.artistDetail(id: try XCTUnwrap(track.artistID), name: track.artistName)
        XCTAssertFalse(detail.topTracks.isEmpty)

        let albums = try await catalog.trendingAlbums(limit: 5)
        let album = try XCTUnwrap(albums.first)
        let albumDetail = try await catalog.albumDetail(for: album)
        XCTAssertFalse(albumDetail.tracks.isEmpty)
        XCTAssertEqual(albumDetail.tracks.first?.trackNumber, 1)

        let playlists = try await catalog.trendingPlaylists(limit: 5)
        let playlist = try XCTUnwrap(playlists.first)
        let playlistDetail = try await catalog.playlistDetail(for: playlist)
        XCTAssertFalse(playlistDetail.tracks.isEmpty)
    }

    func testInternetArchiveNetlabelAndLive() async throws {
        let netlabels = try await catalog.netlabelAlbums(limit: 5)
        XCTAssertFalse(netlabels.isEmpty)
        let detail = try await catalog.albumDetail(for: try XCTUnwrap(netlabels.first))
        XCTAssertFalse(detail.tracks.isEmpty)
        try await assertAudioStream(detail.tracks.first?.streamURL)

        let live = try await catalog.liveConcerts(limit: 5)
        XCTAssertFalse(live.isEmpty)
        XCTAssertEqual(live.first?.kind, .live)
    }

    func testRadioBrowser() async throws {
        let german = try await catalog.topStations(countryCode: "DE", limit: 10)
        XCTAssertGreaterThanOrEqual(german.count, 5)
        let jazz = try await catalog.stations(tag: "jazz", limit: 10)
        XCTAssertFalse(jazz.isEmpty)
        let tags = try await catalog.radio.popularTags(limit: 10)
        XCTAssertFalse(tags.isEmpty)
    }

    func testOpenverseCreativeCommons() async throws {
        let tracks = try await catalog.openverse.searchTracks(query: "piano")
        XCTAssertFalse(tracks.isEmpty)
        XCTAssertTrue(tracks.allSatisfy { $0.license != nil })
        try await assertAudioStream(tracks.first?.streamURL)
    }

    func testUnifiedSearchAndSuggestions() async throws {
        let results = await catalog.search("jazz", options: SearchOptions())
        XCTAssertFalse(results.tracks.isEmpty)
        XCTAssertFalse(results.albums.isEmpty)
        XCTAssertFalse(results.stations.isEmpty)
        XCTAssertNotNil(results.topResult)
        XCTAssertEqual(results.genres.first?.id, "jazz")

        let suggestions = await catalog.suggestions(for: "summ", recentQueries: ["Summer Hits"])
        XCTAssertTrue(suggestions.contains { $0.kind == .recent })
        XCTAssertTrue(suggestions.contains { $0.kind == .item })
    }

    func testGenreMoodAndStations() async throws {
        let genre = try XCTUnwrap(Genre.with(id: "electronic"))
        let content = try await catalog.genreContent(for: genre)
        XCTAssertFalse(content.hotTracks.isEmpty)
        XCTAssertFalse(content.artists.isEmpty)

        let mood = try XCTUnwrap(Mood.all.first)
        let moodTracks = try await catalog.moodTracks(mood, limit: 20)
        XCTAssertFalse(moodTracks.isEmpty)

        let station = try await catalog.stationTracks(for: .genre(genre), page: 0)
        XCTAssertGreaterThanOrEqual(station.count, 10)

        let similar = await catalog.similarTracks(to: try XCTUnwrap(content.hotTracks.first), limit: 10)
        XCTAssertFalse(similar.isEmpty)
    }

    func testPersonalizedMixes() async throws {
        let profile = ListeningProfile(topGenres: ["Electronic", "Lo-Fi"], topArtists: [], totalPlays: 10)
        let discovery = await catalog.discoveryMix(profile: profile, knownTrackIDs: [])
        XCTAssertGreaterThanOrEqual(discovery.count, 10)
        let chill = await catalog.chillMix(profile: profile)
        XCTAssertGreaterThanOrEqual(chill.count, 10)
    }
    func testOEmbedResolvesYouTubeAndSoundCloudLinks() async throws {
        let resolver = OEmbedResolver()
        let video = await resolver.resolve(TransferEntry(title: "", artist: "", youtubeVideoID: "dQw4w9WgXcQ"))
        XCTAssertEqual(video.artist, "Rick Astley")
        XCTAssertEqual(video.title, "Never Gonna Give You Up")

        let sound = await resolver.resolve(TransferEntry(title: "", artist: "", link: URL(string: "https://soundcloud.com/forss/flickermood")))
        XCTAssertEqual(sound.title, "Flickermood")
        XCTAssertEqual(sound.artist, "Forss")

        let missing = await resolver.resolve(TransferEntry(title: "", artist: "", youtubeVideoID: "AAAAAAAAAAA"))
        XCTAssertTrue(missing.needsResolution, "Gelöschte Videos bleiben unaufgelöst")
    }

    func testTransferEngineFindsFreeTrack() async throws {
        let trending = try await catalog.trendingTracks(limit: 5)
        let sample = try XCTUnwrap(trending.first)
        let engine = LibraryTransferEngine(catalog: catalog, sources: [.audius])
        let results = try await engine.match([
            TransferPlaylist(name: "Test", service: .file, entries: [TransferEntry(title: sample.title, artist: sample.artistName)])
        ])
        XCTAssertEqual(results.first?.matchedCount, 1, "\(sample.artistName) – \(sample.title) nicht gefunden")
    }

    func testArchiveLosslessOriginalIsPlayable() async throws {
        let detail = try await catalog.archive.albumDetail(identifier: "jj2008-06-14.mk4")
        let track = try XCTUnwrap(detail.tracks.first)
        XCTAssertNotNil(track.streamURL)
        XCTAssertTrue(track.isDownloadable)
        let lossless = try XCTUnwrap(track.losslessStreamURL, "FLAC-Original erwartet")
        XCTAssertEqual(lossless.pathExtension.lowercased(), "flac")
        try await assertAudioStream(lossless)
    }

    func testArchiveStreamOnlyItemsHideLockedOriginals() async throws {
        let detail = try await catalog.archive.albumDetail(identifier: "gd1977-05-08.111493.mtx.seamons.sbeok.flac16")
        let track = try XCTUnwrap(detail.tracks.first)
        XCTAssertNil(track.losslessStreamURL, "Gesperrte FLAC-Originale dürfen nicht angeboten werden")
        XCTAssertFalse(track.isDownloadable, "Stream-only-Elemente dürfen nicht heruntergeladen werden")
        try await assertAudioStream(track.streamURL)
    }

    func testJamendoFLACStreamExists() async throws {
        let url = try XCTUnwrap(LosslessAudio.jamendoFLACURL(for: URL(string: "https://prod-1.storage.jamendo.com/?trackid=350990&format=mp32")))
        try await assertAudioStream(url)
    }
}
