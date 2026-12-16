import XCTest
@testable import KlangCore

/// Prüft die Abbildung der API-Antworten auf die Domain-Modelle mit realistischen Beispieldaten.
final class DecodingTests: XCTestCase {
    func testAudiusTrackMappingAndFiltering() throws {
        let json = """
        {"data":[
          {"id":"bpP18AM","title":"Baila - Rixx","duration":252,"genre":"Electronic","mood":"Fiery","tags":"techhouse,bass",
           "release_date":"2026-12-08T19:21:28.519588Z","play_count":1325,"favorite_count":57,"is_streamable":true,
           "is_stream_gated":false,"is_downloadable":true,"allowed_api_keys":null,"bpm":130,"musical_key":"C major",
           "permalink":"/mishelrisk/baila-rixx-1",
           "artwork":{"150x150":"https://x/150.jpg","480x480":"https://x/480.jpg","1000x1000":"https://x/1000.jpg","mirrors":["https://m"]},
           "user":{"id":"EOpmr","name":"RIXX","handle":"mishelrisk","follower_count":423,"is_verified":false,
                   "profile_picture":{"150x150":"https://p/150.jpg","mirrors":[]}}},
          {"id":"gated","title":"Premium","is_stream_gated":true,"user":{"id":"u"}},
          {"id":"keyed","title":"Exklusiv","allowed_api_keys":["abc"],"user":{"id":"u"}},
          {"id":"broken","title":12345}
        ]}
        """
        let envelope = try AudiusClient.makeDecoder().decode(AudiusEnvelope<[Lossy<AudiusTrackDTO>]>.self, from: Data(json.utf8))
        let tracks = envelope.data.unwrapped().compactMap(AudiusClient.mapTrack)
        XCTAssertEqual(tracks.count, 1)
        let track = try XCTUnwrap(tracks.first)
        XCTAssertEqual(track.id, "audius:bpP18AM")
        XCTAssertEqual(track.artistName, "RIXX")
        XCTAssertEqual(track.artistID, "audius:EOpmr")
        XCTAssertEqual(track.duration, 252)
        XCTAssertEqual(track.artwork?.large?.absoluteString, "https://x/1000.jpg")
        XCTAssertEqual(track.artwork?.mirrors?.map(\.absoluteString), ["https://m"])
        XCTAssertEqual(ArtworkMirrors.shared.alternatives(for: try XCTUnwrap(track.artwork?.large)).map(\.absoluteString), ["https://m/1000.jpg"])
        XCTAssertEqual(track.streamURL?.absoluteString, "https://api.audius.co/v1/tracks/bpP18AM/stream?app_name=Klang")
        XCTAssertEqual(track.permalink?.absoluteString, "https://audius.co/mishelrisk/baila-rixx-1")
        XCTAssertEqual(track.extraInfo["BPM"], "130")
        XCTAssertTrue(track.isDownloadable)
        XCTAssertEqual(track.year, 2026)
    }

    func testAudiusArtistImagesRegisterMirrors() throws {
        let json = """
        {"id":"u1","name":"Nova","handle":"nova",
         "cover_photo":{"640x":"https://cover.example/content/k1/640x.jpg","2000x":"https://cover.example/content/k1/2000x.jpg","mirrors":["https://spiegel.example"]},
         "profile_picture":{"150x150":"https://cover.example/content/p1/150x150.jpg","mirrors":["https://spiegel.example"]}}
        """
        let dto = try AudiusClient.makeDecoder().decode(AudiusUserDTO.self, from: Data(json.utf8))
        let artist = try XCTUnwrap(AudiusClient.mapArtist(dto))
        let cover = try XCTUnwrap(artist.coverImage)
        XCTAssertEqual(cover.absoluteString, "https://cover.example/content/k1/2000x.jpg")
        XCTAssertEqual(ArtworkMirrors.shared.alternatives(for: cover).map(\.absoluteString), ["https://spiegel.example/content/k1/2000x.jpg"])
        XCTAssertEqual(artist.artwork?.mirrors?.map(\.absoluteString), ["https://spiegel.example"])
    }

    func testAudiusPlaylistAndAlbumMapping() throws {
        let json = """
        {"data":[
          {"id":"p1","playlist_name":"Lo-Fi Nights","is_album":false,"track_count":198,"total_play_count":5000,
           "artwork":{"480x480":"https://a/480.jpg"},"user":{"id":"u1","name":"Audius Playlists"},"permalink":"/x/playlist/lofi"},
          {"id":"a1","playlist_name":"STONELANDS","is_album":true,"track_count":15,"user":{"id":"u2","name":"Tom Finster"}},
          {"id":"priv","playlist_name":"Privat","is_private":true,"user":{"id":"u3"}}
        ]}
        """
        let envelope = try AudiusClient.makeDecoder().decode(AudiusEnvelope<[Lossy<AudiusPlaylistDTO>]>.self, from: Data(json.utf8))
        let dtos = envelope.data.unwrapped()
        let playlists = dtos.compactMap(AudiusClient.mapPlaylist)
        let albums = dtos.compactMap(AudiusClient.mapAlbum)
        XCTAssertEqual(playlists.map(\.title), ["Lo-Fi Nights", "STONELANDS"])
        XCTAssertEqual(albums.map(\.title), ["STONELANDS"])
        XCTAssertEqual(albums.first?.kind, .album)
        XCTAssertEqual(playlists.first?.curatorName, "Audius Playlists")
    }

    func testInternetArchiveFilesBecomeSortedTracks() throws {
        let json = """
        {"metadata":{"identifier":"DWK123","title":"Curses From Past Times (LP)","creator":"ProleteR","date":"2012-03-21",
          "licenseurl":"http://creativecommons.org/licenses/by-nc-nd/3.0/","subject":"ProleteR; instrumental hip-hop; jazz","collection":["netlabels","dustedwax"]},
         "files":[
          {"name":"ProleteR_-_02_-_Downtown_Irony.mp3","format":"VBR MP3","title":"Downtown Irony","track":"02","length":"04:21","creator":"ProleteR"},
          {"name":"ProleteR_-_01_-_April_Showers.mp3","format":"VBR MP3","title":"April Showers","track":"01/12","length":"269.5"},
          {"name":"ProleteR_-_01_-_April_Showers.ogg","format":"Ogg Vorbis","title":"April Showers"},
          {"name":"cover.jpg","format":"JPEG"}
         ]}
        """
        let envelope = try JSONDecoder().decode(ArchiveMetadataEnvelope.self, from: Data(json.utf8))
        let album = Album(source: .internetArchive, sourceID: "DWK123", title: "Curses", artistName: "ProleteR",
                          license: License.creativeCommons(fromURLString: "http://creativecommons.org/licenses/by-nc-nd/3.0/"))
        let tracks = InternetArchiveClient.playableTracks(from: envelope.files!.unwrapped(), identifier: "DWK123", album: album)
        XCTAssertEqual(tracks.map(\.title), ["April Showers", "Downtown Irony"])
        XCTAssertEqual(tracks.first?.trackNumber, 1)
        XCTAssertEqual(tracks.first?.duration ?? 0, 269.5, accuracy: 0.01)
        XCTAssertEqual(tracks.last?.duration, 261)
        XCTAssertEqual(tracks.first?.streamURL?.absoluteString, "https://archive.org/download/DWK123/ProleteR_-_01_-_April_Showers.mp3")
        XCTAssertEqual(tracks.first?.license?.name, "CC BY-NC-ND 3.0")
        XCTAssertTrue(tracks.allSatisfy(\.isDownloadable))
        XCTAssertEqual(InternetArchiveClient.genre(fromSubjects: ["ProleteR; instrumental hip-hop; jazz"]), "Jazz")
        XCTAssertEqual(InternetArchiveClient.sanitize("AC/DC: \"Live\" (1979) AND more"), "AC DC Live 1979 more")
    }

    func testRadioStationFiltering() throws {
        let json = """
        [
         {"stationuuid":"1","name":"  SWR3 ","url":"http://x","url_resolved":"https://liveradio.swr.de/sw282p3/swr3/play.mp3","favicon":"https://swr3.de/icon.png",
          "tags":"news,pop,rock","country":"Germany","countrycode":"DE","codec":"MP3","bitrate":128,"hls":0,"votes":20905,"clickcount":2715,"lastcheckok":1},
         {"stationuuid":"2","name":"OGG Radio","url_resolved":"https://ogg","codec":"OGG","hls":0,"lastcheckok":1},
         {"stationuuid":"3","name":"HLS Radio","url_resolved":"https://x/live.m3u8","codec":"UNKNOWN","hls":1,"lastcheckok":1},
         {"stationuuid":"4","name":"Kaputt","url_resolved":"https://k","codec":"MP3","lastcheckok":0},
         {"stationuuid":"5","name":"SWR3","url_resolved":"https://dup","codec":"MP3","countrycode":"DE","lastcheckok":1}
        ]
        """
        let dtos = try JSONDecoder().decode([Lossy<RadioStationDTO>].self, from: Data(json.utf8)).unwrapped()
        let stations = RadioBrowserClient.map(dtos)
        XCTAssertEqual(stations.map(\.name), ["SWR3", "HLS Radio"])
        XCTAssertEqual(stations.first?.qualityText, "MP3 · 128 kbit/s")
        XCTAssertEqual(stations.first?.subtitle, "Germany · News · Pop · Rock")
        XCTAssertEqual(stations.first?.id, "radio:1")
    }

    func testOpenverseJamendoMapping() throws {
        let json = """
        {"result_count":240,"page_count":12,"results":[
          {"id":"d1a7","title":"Summer Breeze","foreign_landing_url":"https://www.jamendo.com/track/350990",
           "url":"https://prod-1.storage.jamendo.com/?trackid=350990&format=mp32","creator":"SONIC MYSTERY",
           "creator_url":"https://www.jamendo.com/artist/341323/Sonic_Mystery","license":"by-nc-nd","license_version":"3.0",
           "license_url":"https://creativecommons.org/licenses/by-nc-nd/3.0/","source":"jamendo","genres":["ambient","electronic"],
           "mature":false,"duration":143000,"thumbnail":"https://api.openverse.org/v1/audio/d1a7/thumb/",
           "audio_set":{"title":"DIGNITY","foreign_landing_url":"https://www.jamendo.com/album/45992/dignity"}},
          {"id":"adult","title":"X","url":"https://x","mature":true}
        ]}
        """
        let envelope = try OpenverseClient.makeDecoder().decode(OpenverseEnvelope.self, from: Data(json.utf8))
        let tracks = envelope.results.unwrapped().compactMap(OpenverseClient.mapTrack)
        XCTAssertEqual(tracks.count, 1)
        let track = try XCTUnwrap(tracks.first)
        XCTAssertEqual(track.duration, 143)
        XCTAssertEqual(track.albumTitle, "DIGNITY")
        XCTAssertEqual(track.albumID, "jamendo:45992")
        XCTAssertEqual(track.artistID, "jamendo:341323")
        XCTAssertEqual(track.genre, "Ambient")
        XCTAssertEqual(track.license?.name, "CC BY-NC-ND 3.0")
        XCTAssertEqual(track.artwork?.large?.absoluteString, "https://usercontent.jamendo.com?type=album&id=45992&width=600&trackid=350990")
    }

    func testJamendoMapping() throws {
        let json = """
        {"headers":{"status":"success","code":0,"error_message":"","warnings":"","results_count":1},
         "results":[{"id":"1234","name":"Lied","duration":215,"artist_id":"77","artist_name":"Künstlerin","album_name":"Platte",
          "album_id":"55","album_image":"https://usercontent.jamendo.com?type=album&id=55&width=300","image":"https://usercontent.jamendo.com?type=album&id=55&width=300&trackid=1234",
          "audio":"https://prod-1.storage.jamendo.com/?trackid=1234&format=mp32","audiodownload_allowed":false,
          "license_ccurl":"http://creativecommons.org/licenses/by-sa/3.0/","position":3,"releasedate":"2019-05-01",
          "shareurl":"https://www.jamendo.com/track/1234","lyrics":"[00:01.00]Hallo\\n[00:03.00]Welt",
          "musicinfo":{"vocalinstrumental":"vocal","speed":"medium","tags":{"genres":["pop"],"instruments":["guitar"]}}}]}
        """
        let envelope = try JamendoClient.makeDecoder().decode(JamendoEnvelope<JamendoTrackDTO>.self, from: Data(json.utf8))
        let tracks = (envelope.results ?? []).unwrapped().compactMap { JamendoClient.mapTrack($0) }
        let track = try XCTUnwrap(tracks.first)
        XCTAssertEqual(track.id, "jamendo:1234")
        XCTAssertEqual(track.albumID, "jamendo:55")
        XCTAssertEqual(track.artistID, "jamendo:77")
        XCTAssertEqual(track.genre, "Pop")
        XCTAssertFalse(track.isDownloadable)
        XCTAssertEqual(track.trackNumber, 3)
        XCTAssertEqual(track.license?.name, "CC BY-SA 3.0")
        XCTAssertEqual(track.artwork?.small?.absoluteString, "https://usercontent.jamendo.com?type=album&id=55&width=200&trackid=1234")
        XCTAssertTrue(LyricsParser.parse(track.lyrics)?.isSynced ?? false)
        XCTAssertEqual(track.extraInfo["Gesang"], "Mit Gesang")
    }

    func testJamendoErrorHeaderIsDetected() throws {
        let json = """
        {"headers":{"status":"failed","code":5,"error_message":"Jamendo Api Invalid Client Id Error","warnings":"","results_count":0},"results":[]}
        """
        let envelope = try JamendoClient.makeDecoder().decode(JamendoEnvelope<JamendoTrackDTO>.self, from: Data(json.utf8))
        XCTAssertEqual(envelope.headers.status, "failed")
        XCTAssertEqual(envelope.headers.code?.value, 5)
    }

    func testFlexibleDecoders() throws {
        struct Probe: Decodable {
            let a: FlexibleString
            let b: FlexibleInt
            let c: StringOrArray
            let d: JSONPresence?
        }
        let probe = try JSONDecoder().decode(Probe.self, from: Data(#"{"a":12,"b":"34","c":["x","y"],"d":null}"#.utf8))
        XCTAssertEqual(probe.a.value, "12")
        XCTAssertEqual(probe.b.value, 34)
        XCTAssertEqual(probe.c.joined, "x, y")
        XCTAssertNil(probe.d)
    }
}
