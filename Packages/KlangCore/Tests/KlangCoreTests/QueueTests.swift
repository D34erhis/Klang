import XCTest
@testable import KlangCore

final class QueueTests: XCTestCase {
    private func makeTracks(_ count: Int) -> [Track] {
        (0..<count).map { Track(source: .audius, sourceID: "t\($0)", title: "Titel \($0)", artistName: "Band") }
    }

    func testStartAndAdvanceInOrder() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(3), startIndex: 0)
        XCTAssertEqual(queue.current?.track.sourceID, "t0")
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "t1")
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "t2")
        XCTAssertNil(queue.advance(automatic: true), "Ende der Warteschlange ohne Wiederholen")
        XCTAssertEqual(queue.current?.track.sourceID, "t2", "Letzter Titel bleibt aktuell")
    }

    func testStartInMiddle() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(5), startIndex: 3)
        XCTAssertEqual(queue.current?.track.sourceID, "t3")
        XCTAssertEqual(queue.upcomingContext.map(\.track.sourceID), ["t4"])
        XCTAssertEqual(queue.goBack()?.track.sourceID, "t2")
    }

    func testRepeatAllWraps() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(2), startIndex: 1)
        queue.repeatMode = .all
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "t0")
        XCTAssertEqual(queue.goBack()?.track.sourceID, "t1")
    }

    func testRepeatOneRepeatsOnlyAutomatically() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(3), startIndex: 0)
        queue.repeatMode = .one
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "t0")
        XCTAssertEqual(queue.advance(automatic: false)?.track.sourceID, "t1")
    }

    func testUserQueuePlaysBeforeContext() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(3), startIndex: 0)
        let extra = Track(source: .jamendo, sourceID: "x", title: "Extra", artistName: "Gast")
        let later = Track(source: .jamendo, sourceID: "y", title: "Später", artistName: "Gast")
        queue.playLater([later])
        queue.playNext([extra])
        XCTAssertEqual(queue.upcoming.map(\.track.sourceID), ["x", "y", "t1", "t2"])
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "x")
        XCTAssertTrue(queue.currentIsFromUserQueue)
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "y")
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "t1")
        XCTAssertFalse(queue.currentIsFromUserQueue)
    }

    func testGoBackFromUserQueueEntryReturnsToContext() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(3), startIndex: 1)
        queue.playNext([Track(source: .local, sourceID: "l", title: "Lokal", artistName: "Ich")])
        XCTAssertEqual(queue.advance(automatic: false)?.track.sourceID, "l")
        XCTAssertEqual(queue.goBack()?.track.sourceID, "t1")
        XCTAssertEqual(queue.userQueue.first?.track.sourceID, "l", "Nutzer-Eintrag wird wieder vorne eingereiht")
    }

    func testShuffleKeepsCurrentFirstAndContainsAll() {
        var generator = SeededRandomGenerator(seed: 42)
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(10), startIndex: 4, shuffle: false, title: nil, using: &generator)
        queue.setShuffle(true, using: &generator)
        XCTAssertEqual(queue.current?.track.sourceID, "t4")
        XCTAssertEqual(queue.position, 0)
        XCTAssertEqual(Set(queue.order), Set(0..<10))
        XCTAssertEqual(queue.order.first, 4)
        queue.setShuffle(false, using: &generator)
        XCTAssertEqual(queue.order, Array(0..<10))
        XCTAssertEqual(queue.position, 4)
        XCTAssertEqual(queue.upcomingContext.first?.track.sourceID, "t5")
    }

    func testShuffledStartWithoutIndexIsDeterministicWithSeed() {
        var g1 = SeededRandomGenerator(seed: 7)
        var g2 = SeededRandomGenerator(seed: 7)
        var a = PlaybackQueue()
        var b = PlaybackQueue()
        a.start(with: makeTracks(20), startIndex: nil, shuffle: true, title: nil, using: &g1)
        b.start(with: makeTracks(20), startIndex: nil, shuffle: true, title: nil, using: &g2)
        XCTAssertEqual(a.order, b.order)
        XCTAssertEqual(a.current?.track.id, b.current?.track.id)
    }

    func testJumpAndEditing() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(6), startIndex: 0)
        queue.removeUpcomingContext(at: IndexSet(integer: 0)) // entfernt t1
        XCTAssertEqual(queue.upcomingContext.map(\.track.sourceID), ["t2", "t3", "t4", "t5"])
        queue.moveUpcomingContext(from: IndexSet(integer: 3), to: 0) // t5 nach vorne
        XCTAssertEqual(queue.upcomingContext.map(\.track.sourceID), ["t5", "t2", "t3", "t4"])
        XCTAssertEqual(queue.jumpToUpcomingContext(offset: 2)?.track.sourceID, "t3")
        XCTAssertEqual(queue.upcomingContext.map(\.track.sourceID), ["t4"])
        XCTAssertEqual(queue.history.last?.track.sourceID, "t0")
    }

    func testUserQueueJumpSkipsEarlierEntries() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(2), startIndex: 0)
        queue.playLater(makeTracks(4).map { var t = $0; t.id = "u\($0.sourceID)"; return t })
        XCTAssertEqual(queue.jumpToUserQueue(index: 2)?.track.id, "ut2")
        XCTAssertEqual(queue.userQueue.map(\.track.id), ["ut3"])
    }

    func testRelocateMatchesSwiftUISemantics() {
        var values = ["a", "b", "c", "d", "e"]
        values.relocate(fromOffsets: IndexSet([1, 3]), toOffset: 0)
        XCTAssertEqual(values, ["b", "d", "a", "c", "e"])
        var tail = ["a", "b", "c", "d"]
        tail.relocate(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        XCTAssertEqual(tail, ["b", "c", "d", "a"])
        var middle = ["a", "b", "c", "d"]
        middle.relocate(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertEqual(middle, ["b", "a", "c", "d"])
    }

    func testAppendToContextForAutoplay() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(1), startIndex: 0)
        XCTAssertNil(queue.advance(automatic: true))
        queue.appendToContext([Track(source: .audius, sourceID: "auto", title: "Auto", artistName: "Radio")])
        XCTAssertEqual(queue.advance(automatic: true)?.track.sourceID, "auto")
    }

    func testQueueIsCodable() throws {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(4), startIndex: 2, title: "Album · Test")
        queue.playNext([Track(source: .local, sourceID: "n", title: "N", artistName: "A")])
        let data = try JSONEncoder().encode(queue)
        let decoded = try JSONDecoder().decode(PlaybackQueue.self, from: data)
        XCTAssertEqual(decoded, queue)
        XCTAssertEqual(decoded.contextTitle, "Album · Test")
    }

    func testPeekNextMatchesAdvance() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(3), startIndex: 1)
        XCTAssertEqual(queue.peekNext?.track.sourceID, "t2")
        queue.playNext([Track(source: .local, sourceID: "n", title: "N", artistName: "A")])
        let peeked = queue.peekNext
        XCTAssertEqual(peeked?.track.sourceID, "n")
        XCTAssertEqual(queue.advance(automatic: true)?.id, peeked?.id, "Vorgeladener Eintrag ist identisch")
        queue.repeatMode = .one
        XCTAssertEqual(queue.peekNext?.id, queue.current?.id)
        queue.repeatMode = .all
        _ = queue.advance(automatic: true) // t2
        XCTAssertEqual(queue.peekNext?.track.sourceID, "t0", "Wiederholen springt an den Anfang")
        queue.repeatMode = .off
        XCTAssertNil(queue.peekNext)
    }

    func testRewindToStart() {
        var queue = PlaybackQueue()
        queue.start(with: makeTracks(3), startIndex: 2)
        XCTAssertEqual(queue.rewindToStart()?.track.sourceID, "t0")
        XCTAssertEqual(queue.upcomingContext.count, 2)
    }

    func testRepeatModeCycle() {
        XCTAssertEqual(RepeatMode.off.next, .all)
        XCTAssertEqual(RepeatMode.all.next, .one)
        XCTAssertEqual(RepeatMode.one.next, .off)
    }
}
