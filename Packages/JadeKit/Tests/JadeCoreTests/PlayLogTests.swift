import XCTest
import GRDB
@testable import JadeCore

final class PlayLogTests: XCTestCase {
    func seeded() async throws -> AppDatabase {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try TrackRecord(id: "t1", name: "Lunga", durationSeconds: 600, playCount: 3).insert(db)
            try TrackRecord(id: "t2", name: "Breve", durationSeconds: 100).insert(db)
        }
        return db
    }

    func testRulesHalfOrFourMinutes() {
        XCTAssertFalse(PlayRules.isCounted(secondsPlayed: 29, durationSeconds: 40))
        XCTAssertTrue(PlayRules.isCounted(secondsPlayed: 50, durationSeconds: 100))
        XCTAssertFalse(PlayRules.isCounted(secondsPlayed: 49, durationSeconds: 100))
        XCTAssertTrue(PlayRules.isCounted(secondsPlayed: 240, durationSeconds: 1200), "4 minutes is enough for long songs")
        XCTAssertFalse(PlayRules.isCounted(secondsPlayed: 200, durationSeconds: nil))
        XCTAssertTrue(PlayRules.isSkip(secondsPlayed: 10, endedByUser: true))
        XCTAssertFalse(PlayRules.isSkip(secondsPlayed: 10, endedByUser: false), "a song that ends is not a skip")
        XCTAssertFalse(PlayRules.isSkip(secondsPlayed: 45, endedByUser: true))
    }

    func testFinishDecidesCountedAndSkipped() async throws {
        let db = try await seeded()
        let skip = try await db.startPlay(trackId: "t1", durationSeconds: 600)
        try await db.finishPlay(id: skip, secondsPlayed: 8, endedByUser: true)
        let full = try await db.startPlay(trackId: "t2", durationSeconds: 100)
        try await db.finishPlay(id: full, secondsPlayed: 100, endedByUser: false)

        let forServer = try db.playsForServer(limit: 10)
        XCTAssertEqual(forServer.map(\.trackId), ["t1", "t2"])
        XCTAssertEqual(forServer.map(\.skipped), [true, false])
        XCTAssertEqual(try db.playsForJellyfin(limit: 10).map(\.trackId), ["t2"], "only plays that count reach Jellyfin")
    }

    func testContextGoesToTheServer() async throws {
        let db = try await seeded()
        let play = try await db.startPlay(trackId: "t2", durationSeconds: 100, context: "mix:today")
        try await db.finishPlay(id: play, secondsPlayed: 5, endedByUser: true)
        let plain = try await db.startPlay(trackId: "t1", durationSeconds: 600)
        try await db.finishPlay(id: plain, secondsPlayed: 600, endedByUser: false)
        XCTAssertEqual(try db.playsForServer(limit: 10).map(\.context), ["mix:today", nil])
    }

    func testOpenPlaysWaitThenCloseWithLastLength() async throws {
        let db = try await seeded()
        let id = try await db.startPlay(trackId: "t1", durationSeconds: 600, at: Date(timeIntervalSince1970: 1000))
        try await db.updatePlay(id: id, secondsPlayed: 300)
        XCTAssertTrue(try db.playsForServer(limit: 10).isEmpty, "a song still playing is not sent")
        try await db.closeOpenPlays()
        let closed = try db.playsForJellyfin(limit: 10)
        XCTAssertEqual(closed.map(\.secondsPlayed), [300])
        // Finishing it again later changes nothing.
        try await db.finishPlay(id: id, secondsPlayed: 5, endedByUser: true)
        XCTAssertEqual(try db.playsForServer(limit: 10).map(\.skipped), [false])
    }

    func testReporterSendsAndBumpsLocalCount() async throws {
        let db = try await seeded()
        try await db.recordPlay(trackId: "t1", at: Date(timeIntervalSince1970: 10))
        let skip = try await db.startPlay(trackId: "t2", durationSeconds: 100)
        try await db.finishPlay(id: skip, secondsPlayed: 3, endedByUser: true)
        let jellyfin = FakeCounts()
        let server = FakeHistory()
        await PlayReporter(db: db).flush(jellyfin: jellyfin, server: server)

        XCTAssertEqual(jellyfin.calls.map(\.0), ["t1"])
        XCTAssertEqual(jellyfin.calls.map(\.1), [Date(timeIntervalSince1970: 10)])
        XCTAssertEqual(server.batches.flatMap { $0 }.map(\.trackId), ["t1", "t2"])
        XCTAssertEqual(try db.track(id: "t1")?.playCount, 4, "the play is in Jellyfin's count now")

        // Nothing left: a second flush sends nothing.
        await PlayReporter(db: db).flush(jellyfin: jellyfin, server: server)
        XCTAssertEqual(jellyfin.calls.count, 1)
        XCTAssertEqual(server.batches.count, 1)
    }

    func testTracksByIdKeepOrder() async throws {
        let db = try await seeded()
        XCTAssertEqual(try db.tracks(ids: ["t2", "missing", "t1"]).map(\.id), ["t2", "t1"])
        XCTAssertEqual(try db.tracks(ids: []), [])
    }

    func testReporterKeepsPlaysWhenOffline() async throws {
        let db = try await seeded()
        try await db.recordPlay(trackId: "t1")
        try await db.recordPlay(trackId: "t2")
        let down = FakeCounts(failing: true)
        let serverDown = FakeHistory(failing: true)
        await PlayReporter(db: db).flush(jellyfin: down, server: serverDown)
        XCTAssertEqual(down.calls.count, 1, "stops at the first failure")
        XCTAssertEqual(try db.playsForJellyfin(limit: 10).count, 2)
        XCTAssertEqual(try db.playsForServer(limit: 10).count, 2)
        XCTAssertEqual(try db.track(id: "t1")?.playCount, 3)

        // Without Jade-Server the plays wait for it, also after Jellyfin got them.
        await PlayReporter(db: db).flush(jellyfin: FakeCounts(), server: nil)
        XCTAssertTrue(try db.playsForJellyfin(limit: 10).isEmpty)
        XCTAssertEqual(try db.playsForServer(limit: 10).count, 2)
    }
}

final class FakeCounts: PlayCountDestination, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(String, Date)] = []
    let failing: Bool
    init(failing: Bool = false) { self.failing = failing }
    var calls: [(String, Date)] { lock.withLock { _calls } }

    func markPlayed(trackId: String, at date: Date) async throws {
        lock.withLock { _calls.append((trackId, date)) }
        if failing { throw URLError(.notConnectedToInternet) }
    }
}

final class FakeHistory: PlayHistoryDestination, @unchecked Sendable {
    private let lock = NSLock()
    private var _batches: [[PendingPlay]] = []
    let failing: Bool
    init(failing: Bool = false) { self.failing = failing }
    var batches: [[PendingPlay]] { lock.withLock { _batches } }

    func send(_ plays: [PendingPlay]) async throws {
        if failing { throw URLError(.notConnectedToInternet) }
        lock.withLock { _batches.append(plays) }
    }
}
