import XCTest
import GRDB
@testable import JadeCore

final class DownloadQueriesTests: XCTestCase {
    func seeded() async throws -> AppDatabase {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            for i in 1...3 { try TrackRecord(id: "t\(i)", name: "Song \(i)", durationSeconds: 100).insert(db) }
        }
        return db
    }

    func testEnqueueSkipsTracksAlreadyQueuedOrDone() async throws {
        let db = try await seeded()
        try await db.enqueueDownloads(trackIds: ["t1", "t2"], at: Date(timeIntervalSince1970: 1))
        try await db.markDownloaded(trackId: "t1", fileName: "t1.flac", bytes: 1000)
        try await db.enqueueDownloads(trackIds: ["t1", "t2", "t3"], at: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(try db.pendingDownloads().map(\.trackId), ["t2", "t3"])
        XCTAssertEqual(try db.download(trackId: "t1")?.state, .done)
    }

    func testFailedDownloadsAreRetriedWhenEnqueuedAgain() async throws {
        let db = try await seeded()
        try await db.enqueueDownloads(trackIds: ["t1"])
        try await db.markDownloadFailed(trackId: "t1", error: "offline")
        XCTAssertEqual(try db.pendingDownloads().count, 0)
        XCTAssertEqual(try db.download(trackId: "t1")?.error, "offline")
        try await db.enqueueDownloads(trackIds: ["t1"])
        XCTAssertEqual(try db.download(trackId: "t1")?.state, .queued)
        XCTAssertNil(try db.download(trackId: "t1")?.error)
    }

    func testRetryFailedRequeuesAll() async throws {
        let db = try await seeded()
        try await db.enqueueDownloads(trackIds: ["t1", "t2"])
        try await db.markDownloadFailed(trackId: "t1", error: "x")
        try await db.markDownloadFailed(trackId: "t2", error: "x")
        try await db.retryFailedDownloads()
        XCTAssertEqual(try db.pendingDownloads().map(\.trackId), ["t1", "t2"])
    }

    func testDownloadedTracksAndTotals() async throws {
        let db = try await seeded()
        try await db.enqueueDownloads(trackIds: ["t2", "t1"])
        try await db.markDownloaded(trackId: "t2", fileName: "t2.mp3", bytes: 500)
        try await db.markDownloaded(trackId: "t1", fileName: "t1.flac", bytes: 1500)
        var it = db.observeDownloadedTracks().makeAsyncIterator()
        let ids = try await it.next()?.map(\.id)
        XCTAssertEqual(ids, ["t1", "t2"])
        XCTAssertEqual(try db.downloadedBytes(), 2000)
        XCTAssertEqual(try db.downloadedFileName(trackId: "t1"), "t1.flac")
        XCTAssertNil(try db.downloadedFileName(trackId: "t3"))
        var states = db.observeDownloadStates().makeAsyncIterator()
        let first = try await states.next()
        XCTAssertEqual(first?["t1"], .done)
    }

    func testRemoveReturnsFileNames() async throws {
        let db = try await seeded()
        try await db.enqueueDownloads(trackIds: ["t1", "t2", "t3"])
        try await db.markDownloaded(trackId: "t1", fileName: "t1.flac", bytes: 10)
        let removed = try await db.removeDownloads(trackIds: ["t1", "t2"])
        XCTAssertEqual(removed, ["t1.flac"])
        XCTAssertNil(try db.download(trackId: "t2"))
        let all = try await db.removeAllDownloads()
        XCTAssertEqual(all, [])
        XCTAssertNil(try db.download(trackId: "t3"))
    }

    func testFileNaming() {
        XCTAssertEqual(DownloadNaming.fileName(trackId: "abc", suggested: "01 - Song.FLAC", container: "mp3"), "abc.flac")
        XCTAssertEqual(DownloadNaming.fileName(trackId: "abc", suggested: nil, container: "mov,mp4,m4a"), "abc.m4a")
        XCTAssertEqual(DownloadNaming.fileName(trackId: "abc", suggested: "noext", container: nil), "abc.mp3")
        XCTAssertEqual(DownloadNaming.fileName(trackId: "../x", suggested: nil, container: "flac"), "x.flac")
    }
}

final class DownloadQueueTests: XCTestCase {
    func testQueueListsQueuedThenFailedWithTracks() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            for i in 1...3 { try TrackRecord(id: "t\(i)", name: "Song \(i)").insert(db) }
        }
        try await db.enqueueDownloads(trackIds: ["t1", "t2", "t3"])
        try await db.markDownloaded(trackId: "t2", fileName: "t2.mp3", bytes: 1)
        try await db.markDownloadFailed(trackId: "t1", error: "x")
        var it = db.observeDownloadQueue().makeAsyncIterator()
        let items = try await it.next()
        XCTAssertEqual(items?.map(\.track.id), ["t3", "t1"])
        XCTAssertEqual(items?.map(\.download.state), [.queued, .failed])
    }
}

final class DownloadedAlbumsTests: XCTestCase {
    func testAlbumsWithDownloadedSongs() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try AlbumRecord(id: "al1", name: "B", sortName: "b").insert(db)
            try AlbumRecord(id: "al2", name: "A", sortName: "a").insert(db)
            try TrackRecord(id: "t1", name: "x", albumId: "al1").insert(db)
            try TrackRecord(id: "t2", name: "y", albumId: "al2").insert(db)
        }
        try await db.enqueueDownloads(trackIds: ["t1", "t2"])
        try await db.markDownloaded(trackId: "t1", fileName: "t1.mp3", bytes: 1)
        var it = db.observeDownloadedAlbums().makeAsyncIterator()
        let ids = try await it.next()?.map(\.id)
        XCTAssertEqual(ids, ["al1"])
    }
}
