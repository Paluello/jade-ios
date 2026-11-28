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
}
