import XCTest
@testable import JadeJam

final class JamFrameTests: XCTestCase {
    func testMessagesSurviveSplitsAndJoins() throws {
        let messages: [JamMessage] = [
            .ping(guestTimeMs: 42),
            .edit(.add(tracks: [JamTrack(id: "t1", name: "Uno", container: "flac")], next: true)),
            .state(JamRoomState(hostName: "Mattia", queue: [JamTrack(id: "t1", name: "Uno")], currentIndex: 0, isPlaying: true,
                                positionSeconds: 12.5, hostTimeMs: 1000, addedBy: [nil], revision: 3)),
            .closed(reason: "fine"),
        ]
        var bytes = Data()
        for message in messages { bytes.append(try JamFrame.encode(message)) }
        var reader = JamFrameReader<JamMessage>()
        var out: [JamMessage] = []
        // Three bytes at a time, as a slow network might hand them over.
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + 3, bytes.count)
            out += try reader.push(bytes.subdata(in: offset..<end))
            offset = end
        }
        XCTAssertEqual(out, messages)
    }

    func testTooLargeFrameIsRefused() {
        var reader = JamFrameReader<JamMessage>()
        XCTAssertThrowsError(try reader.push(Data([0x7f, 0xff, 0xff, 0xff])))
    }
}

final class JamClockTests: XCTestCase {
    func testOffsetFromTheFastestRoundTrip() {
        var clock = JamClock()
        // Host is 5 s ahead. A slow, lopsided sample first, then a quick one.
        clock.add(sentMs: 0, hostMs: 5_400, receivedMs: 600)
        clock.add(sentMs: 1_000, hostMs: 6_020, receivedMs: 1_040)
        XCTAssertEqual(clock.offsetMs, 5_000, accuracy: 1)
        XCTAssertEqual(clock.roundTripMs, 40)
        XCTAssertEqual(clock.hostTime(fromGuestMs: 2_000), 7_000)
    }
}

final class JamStateTests: XCTestCase {
    func testExpectedPositionMovesOnlyWhilePlaying() {
        var state = JamRoomState(hostName: "M", queue: [JamTrack(id: "a", name: "A", durationSeconds: 200)], currentIndex: 0,
                                 isPlaying: true, positionSeconds: 10, hostTimeMs: 1_000)
        XCTAssertEqual(state.expectedPosition(atHostTimeMs: 4_000), 13)
        XCTAssertEqual(state.expectedPosition(atHostTimeMs: 999_000), 200, "never past the end")
        state.isPlaying = false
        XCTAssertEqual(state.expectedPosition(atHostTimeMs: 4_000), 10)
    }

    func testSmallDriftIsLeftAlone() {
        XCTAssertFalse(JamSync.needsSeek(actual: 10.4, expected: 10))
        XCTAssertTrue(JamSync.needsSeek(actual: 12, expected: 10))
    }
}

final class JamQueueRulesTests: XCTestCase {
    let ids = ["a", "b", "c", "d"]

    func testRemoveChecksTheSongId() {
        XCTAssertEqual(JamQueueRules.check(.remove(position: 2, trackId: "c"), queueIds: ids, currentIndex: 1), .apply(.remove(position: 2, trackId: "c")))
        XCTAssertEqual(JamQueueRules.check(.remove(position: 2, trackId: "x"), queueIds: ids, currentIndex: 1), .stale)
        XCTAssertEqual(JamQueueRules.check(.remove(position: 1, trackId: "b"), queueIds: ids, currentIndex: 1), .stale, "not the song playing")
    }

    func testMoveCountsFromTheFirstUpcomingSong() {
        // Playing "b": upcoming is c, d.
        XCTAssertEqual(JamQueueRules.check(.move(from: 1, to: 0, trackId: "d"), queueIds: ids, currentIndex: 1), .apply(.move(from: 1, to: 0, trackId: "d")))
        XCTAssertEqual(JamQueueRules.check(.move(from: 1, to: 0, trackId: "c"), queueIds: ids, currentIndex: 1), .stale)
        XCTAssertEqual(JamQueueRules.check(.move(from: 0, to: 5, trackId: "c"), queueIds: ids, currentIndex: 1), .stale)
    }

    func testAppliedMatchesWhatTheHostDoes() {
        let queue = ids.map { JamTrack(id: $0, name: $0) }
        let moved = JamQueueRules.applied(.move(from: 1, to: 0, trackId: "d"), to: queue, currentIndex: 1)
        XCTAssertEqual(moved.queue.map(\.id), ["a", "b", "d", "c"])
        let moved2 = JamQueueRules.applied(.move(from: 0, to: 2, trackId: "c"), to: queue, currentIndex: 1)
        XCTAssertEqual(moved2.queue.map(\.id), ["a", "b", "d", "c"])
        let added = JamQueueRules.applied(.add(tracks: [JamTrack(id: "x", name: "x")], next: true), to: queue, currentIndex: 1)
        XCTAssertEqual(added.queue.map(\.id), ["a", "b", "x", "c", "d"])
        let removed = JamQueueRules.applied(.remove(position: 0, trackId: "a"), to: queue, currentIndex: 1)
        XCTAssertEqual(removed.queue.map(\.id), ["b", "c", "d"])
        XCTAssertEqual(removed.currentIndex, 0)
    }
}

final class JamInviteTests: XCTestCase {
    func testLinkRoundTrip() {
        let link = JamInvite.link(ticket: "endpointabc123", hostName: "Mattia R")
        XCTAssertEqual(JamInvite.parse(link.absoluteString), .init(ticket: "endpointabc123", hostName: "Mattia R"))
        XCTAssertEqual(JamInvite.parse("  endpointxyz9 \n"), .init(ticket: "endpointxyz9", hostName: nil))
        XCTAssertNil(JamInvite.parse("https://example.com"))
        XCTAssertNil(JamInvite.parse("endpoint with spaces"))
    }
}
