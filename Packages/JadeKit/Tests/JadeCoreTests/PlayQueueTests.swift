import XCTest
@testable import JadeCore

final class PlayQueueTests: XCTestCase {
    func testInsertNextGoesRightAfterCurrent() {
        var q = PlayQueue(items: ["a", "b", "c"], index: 1)
        q.insertNext(["x", "y"])
        XCTAssertEqual(q.items, ["a", "b", "x", "y", "c"])
        XCTAssertEqual(q.current, "b")
    }

    func testAppendGoesAtTheEnd() {
        var q = PlayQueue(items: ["a", "b"], index: 0)
        q.append(["z"])
        XCTAssertEqual(q.items, ["a", "b", "z"])
        XCTAssertEqual(q.index, 0)
    }

    func testOnEmptyQueueBothStartFromZero() {
        var q = PlayQueue<String>()
        XCTAssertNil(q.current)
        q.insertNext(["x"])
        XCTAssertEqual(q.items, ["x"])
        XCTAssertEqual(q.index, 0)
        var r = PlayQueue<String>()
        r.append(["y"])
        XCTAssertEqual(r.current, "y")
    }

    func testRemoveUpcomingKeepsCurrent() {
        var q = PlayQueue(items: ["a", "b", "c", "d"], index: 1)
        q.remove(at: 3)
        q.remove(at: 1) // the playing song can't be removed
        q.remove(at: 0) // a played one before current shifts the index
        XCTAssertEqual(q.items, ["b", "c"])
        XCTAssertEqual(q.index, 0)
        XCTAssertEqual(q.current, "b")
    }

    func testMoveUpcoming() {
        var q = PlayQueue(items: ["a", "b", "c", "d"], index: 0)
        q.moveUpcoming(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(q.items, ["a", "d", "b", "c"])
        XCTAssertEqual(q.current, "a")
    }

    func testReplaceUpcomingKeepsPlayedAndCurrent() {
        var q = PlayQueue(items: ["a", "b", "c", "d"], index: 1)
        q.replaceUpcoming(["d", "c", "x"])
        XCTAssertEqual(q.items, ["a", "b", "d", "c", "x"])
        XCTAssertEqual(q.current, "b")
    }

    func testInterleaveOneSuggestionEveryThreeSongs() {
        let mixed = SmartShuffle.interleave(["1", "2", "3", "4", "5", "6", "7"], with: ["s1", "s2", "s3"], every: 3)
        XCTAssertEqual(mixed, ["1", "2", "3", "s1", "4", "5", "6", "s2", "7", "s3"])
        XCTAssertEqual(SmartShuffle.interleave([], with: ["s1", "s2"], every: 3), ["s1", "s2"], "at the end of the queue the music goes on")
    }

    func testRestoreOrderAfterShuffle() {
        let original = ["a", "b", "c", "d"]
        // Shuffled, "c" removed by hand, "x" added with Riproduci dopo.
        let restored = SmartShuffle.restoreOrder(["d", "x", "a", "b"], original: original, id: { $0 })
        XCTAssertEqual(restored, ["a", "b", "d", "x"])
        XCTAssertEqual(SmartShuffle.restoreOrder(["b", "a", "a"], original: ["a", "b"], id: { $0 }), ["a", "b", "a"])
    }
}
