import XCTest
@testable import KlangCore

/// Ersatz-Server für Cover: Audius liefert jedes Bild über mehrere Server aus.
final class ArtworkMirrorTests: XCTestCase {
    func testAlternativesReplaceOnlyTheServer() throws {
        let mirrors = ArtworkMirrors()
        let primary = try XCTUnwrap(URL(string: "https://a.example/content/cid/480x480.jpg"))
        mirrors.register(urls: [primary], mirrors: [
            try XCTUnwrap(URL(string: "https://b.example")),
            try XCTUnwrap(URL(string: "https://A.EXAMPLE")),
            try XCTUnwrap(URL(string: "https://c.example:8443/wird/ignoriert"))
        ])

        XCTAssertEqual(
            mirrors.alternatives(for: primary).map(\.absoluteString),
            ["https://b.example/content/cid/480x480.jpg", "https://c.example:8443/content/cid/480x480.jpg"],
            "Der eigene Server wird ausgelassen, Pfad und Datei bleiben gleich"
        )
        XCTAssertTrue(mirrors.alternatives(for: try XCTUnwrap(URL(string: "https://a.example/content/andere/480x480.jpg"))).isEmpty)
        XCTAssertTrue(ArtworkMirrors().alternatives(for: primary).isEmpty)
    }

    func testFailingServersAreTriedLastUntilThePenaltyExpires() throws {
        let mirrors = ArtworkMirrors()
        let primary = try XCTUnwrap(URL(string: "https://a.example/content/cid/150x150.jpg"))
        mirrors.register(urls: [primary], mirrors: [
            try XCTUnwrap(URL(string: "https://b.example")),
            try XCTUnwrap(URL(string: "https://c.example"))
        ])
        let now = Date(timeIntervalSince1970: 1_000_000)

        mirrors.markFailed(try XCTUnwrap(URL(string: "https://b.example/content/andere/1.jpg")), at: now)
        XCTAssertTrue(mirrors.isFailing(try XCTUnwrap(URL(string: "https://B.example/x.jpg")), now: now))
        XCTAssertEqual(mirrors.alternatives(for: primary, now: now).compactMap(\.host), ["c.example", "b.example"])

        let later = now.addingTimeInterval(ArtworkMirrors.failurePenalty + 1)
        XCTAssertFalse(mirrors.isFailing(try XCTUnwrap(URL(string: "https://b.example/x.jpg")), now: later))
        XCTAssertEqual(mirrors.alternatives(for: primary, now: later).compactMap(\.host), ["b.example", "c.example"])

        mirrors.markFailed(try XCTUnwrap(URL(string: "https://c.example/y.jpg")), at: now)
        mirrors.markSucceeded(try XCTUnwrap(URL(string: "https://c.example/z.jpg")))
        XCTAssertFalse(mirrors.isFailing(try XCTUnwrap(URL(string: "https://c.example/y.jpg")), now: now))
    }

    func testArtworkKeepsMirrorsWhenSavedAndReadsOlderData() throws {
        let artwork = try XCTUnwrap(Artwork(
            small: "https://a.example/content/gespeichert/150x150.jpg",
            medium: nil,
            large: "https://a.example/content/gespeichert/1000x1000.jpg",
            mirrors: ["https://b.example", "kein-link", ""]
        ))
        XCTAssertEqual(artwork.mirrors?.map(\.absoluteString), ["https://b.example"])

        let decoded = try JSONDecoder().decode(Artwork.self, from: JSONEncoder().encode(artwork))
        XCTAssertEqual(decoded, artwork)
        let large = try XCTUnwrap(decoded.large)
        XCTAssertEqual(
            ArtworkMirrors.shared.alternatives(for: large).map(\.absoluteString),
            ["https://b.example/content/gespeichert/1000x1000.jpg"],
            "Gelesene Cover melden ihre Ersatz-Server an"
        )

        let older = try JSONDecoder().decode(Artwork.self, from: Data(#"{"small":"https://x.example/s.jpg","large":"https://x.example/l.jpg"}"#.utf8))
        XCTAssertNil(older.mirrors)
        XCTAssertEqual(older.best?.absoluteString, "https://x.example/l.jpg")

        XCTAssertNil(Artwork(small: "https://y.example/s.jpg", medium: nil, large: nil, mirrors: []).flatMap(\.mirrors))
        XCTAssertNil(Artwork(small: "", medium: nil, large: nil, mirrors: ["https://b.example"]))
    }
}
