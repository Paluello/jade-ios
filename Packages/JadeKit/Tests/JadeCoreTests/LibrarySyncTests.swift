import XCTest
import GRDB
import JellyfinKit
@testable import JadeCore

/// Generates library pages on demand, so huge libraries never sit in memory.
/// `deleted` items are gone from the server (total shrinks); `skipped` items exist but a page fails to return them.
actor FakeLibrarySource: LibrarySource {
    struct Call: Equatable { let kind: ItemKind; let startIndex: Int; let limit: Int; let since: Date? }

    var counts: [ItemKind: Int]
    var deleted: Set<String> = []
    var skipped: Set<String> = []
    var failAtStartIndex: [ItemKind: Int] = [:]
    var alwaysFail = false
    private(set) var calls: [Call] = []

    init(artists: Int = 0, albums: Int = 0, tracks: Int = 0) {
        counts = [.artist: artists, .album: albums, .track: tracks]
    }

    func setCount(_ kind: ItemKind, _ value: Int) { counts[kind] = value }
    func setDeleted(_ ids: Set<String>) { deleted = ids }
    func setSkipped(_ ids: Set<String>) { skipped = ids }
    func setFail(_ kind: ItemKind, at index: Int?) { failAtStartIndex[kind] = index }
    func setAlwaysFail(_ value: Bool) { alwaysFail = value }

    func page(kind: ItemKind, startIndex: Int, limit: Int, since: Date?) async throws -> ItemsPage {
        calls.append(Call(kind: kind, startIndex: startIndex, limit: limit, since: since))
        if alwaysFail { throw JellyfinError.serverUnreachable }
        if failAtStartIndex[kind] == startIndex { throw JellyfinError.serverUnreachable }
        let prefix = kind == .artist ? "ar" : kind == .album ? "al" : "t"
        let deletedHere = deleted.filter { $0.hasPrefix(prefix) && Int($0.dropFirst(prefix.count)) != nil }
        let total = (counts[kind] ?? 0) - deletedHere.count
        var items: [BaseItemDTO] = []
        var position = 0
        var i = 0
        // Walk ids in order, skipping deleted ones, until the requested window is filled.
        while position < startIndex + limit && i < (counts[kind] ?? 0) {
            let id = "\(prefix)\(i)"
            i += 1
            if deleted.contains(id) { continue }
            if position >= startIndex && !skipped.contains(id) {
                items.append(BaseItemDTO(id: id, name: "Item \(i)", albumId: kind == .track ? "al\((i - 1) % 10)" : nil))
            }
            position += 1
        }
        return ItemsPage(items: items, totalRecordCount: total, startIndex: startIndex)
    }
}

final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
}

final class LibrarySyncTests: XCTestCase {
    func count(_ db: AppDatabase, _ table: String) throws -> Int {
        try db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)") ?? 0 }
    }

    func testFullSyncPagesThroughLargeLibrary() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(artists: 3, albums: 10, tracks: 1200)
        try await LibrarySync(db: db, source: source).run(.full)
        let trackCalls = await source.calls.filter { $0.kind == .track }
        XCTAssertEqual(trackCalls.map(\.startIndex), [0, 500, 1000])
        XCTAssertEqual(try count(db, "track"), 1200)
        XCTAssertEqual(try count(db, "album"), 10)
        XCTAssertEqual(try count(db, "artist"), 3)
        XCTAssertNotNil(try db.syncState().lastFullSync)
        XCTAssertNil(try db.syncState().inProgressKind)
    }

    func testFullSyncRemovesDeletedItems() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(albums: 2, tracks: 5)
        let sync = LibrarySync(db: db, source: source)
        try await sync.run(.full)
        await source.setDeleted(["t2", "al1"])
        try await sync.run(.full)
        let ids = try await db.writer.read { try String.fetchAll($0, sql: "SELECT id FROM track ORDER BY id") }
        XCTAssertEqual(ids, ["t0", "t1", "t3", "t4"])
        XCTAssertEqual(try count(db, "album"), 1)
    }

    func testDeltaUsesLastSyncDate() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(tracks: 3)
        let clock = Clock()
        let first = clock.now
        let sync = LibrarySync(db: db, source: source, now: { clock.now })
        try await sync.run(.full)
        clock.now = first.addingTimeInterval(3600)
        try await sync.run(.delta)
        let deltaCalls = await source.calls.suffix(3)
        let expected = first.addingTimeInterval(-LibrarySync.deltaOverlap)
        XCTAssertEqual(deltaCalls.map(\.since), [expected, expected, expected])
        XCTAssertEqual(try db.syncState().lastDeltaSync, first.addingTimeInterval(3600))
    }

    func testCheckedKindTurnsFullWhenAlbumCountDiffers() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(albums: 3)
        let sync = LibrarySync(db: db, source: source)
        try await sync.run(.full)
        let same = try await sync.checkedKind()
        XCTAssertEqual(same, .delta)
        await source.setCount(.album, 4)
        let more = try await sync.checkedKind()
        XCTAssertEqual(more, .full)
    }

    func testCheckedKindTurnsFullWhenTrackCountDiffers() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(albums: 3, tracks: 20)
        let sync = LibrarySync(db: db, source: source)
        try await sync.run(.full)
        let same = try await sync.checkedKind()
        XCTAssertEqual(same, .delta)
        // Same albums, more songs: an album synced mid-scan, before Jellyfin had read its songs.
        await source.setCount(.track, 32)
        let more = try await sync.checkedKind()
        XCTAssertEqual(more, .full)
    }

    func testDeltaWithoutPreviousSyncRunsFull() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(tracks: 3)
        try await LibrarySync(db: db, source: source).run(.delta)
        XCTAssertNotNil(try db.syncState().lastFullSync)
        let sinces = await source.calls.map(\.since)
        XCTAssertTrue(sinces.allSatisfy { $0 == nil })
    }

    func testInterruptedSyncResumes() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(tracks: 1200)
        await source.setFail(.track, at: 1000)
        let sync = LibrarySync(db: db, source: source)
        do {
            try await sync.run(.full)
            XCTFail("expected failure")
        } catch {}
        XCTAssertEqual(try db.syncState().inProgressStartIndex, 1000)
        XCTAssertEqual(try db.syncState().inProgressItemKind, ItemKind.track.rawValue)
        XCTAssertEqual(try count(db, "track"), 1000)

        await source.setFail(.track, at: nil)
        let before = await source.calls.count
        try await sync.run(.full)
        let resumed = await source.calls.dropFirst(before)
        XCTAssertEqual(resumed.map(\.startIndex), [1000])
        XCTAssertEqual(resumed.map(\.kind), [.track])
        XCTAssertEqual(try count(db, "track"), 1200)
        XCTAssertNil(try db.syncState().inProgressKind)
    }

    func testInterruptedFullStillPrunesAfterResume() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(tracks: 1200)
        let sync = LibrarySync(db: db, source: source)
        try await sync.run(.full)
        await source.setDeleted(["t5"])
        await source.setFail(.track, at: 1000)
        do { try await sync.run(.full) } catch {}
        await source.setFail(.track, at: nil)
        try await sync.run(.full)
        let hasT5 = try await db.writer.read { try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM track WHERE id = 't5')") }
        XCTAssertEqual(hasT5, false)
        XCTAssertEqual(try count(db, "track"), 1199)
    }

    func testLargeLibraryPagesWithoutLoadingAll() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(tracks: 50_000)
        try await LibrarySync(db: db, source: source).run(.full)
        XCTAssertEqual(try count(db, "track"), 50_000)
        let maxLimit = await source.calls.map(\.limit).max()
        XCTAssertEqual(maxLimit, 500)
    }

    func testOfflineLaunchReadsLocalData() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(albums: 2, tracks: 4)
        let sync = LibrarySync(db: db, source: source)
        try await sync.run(.full)
        await source.setAlwaysFail(true)
        do {
            try await sync.run(.delta)
            XCTFail("expected serverUnreachable")
        } catch {
            XCTAssertEqual(error as? JellyfinError, .serverUnreachable)
        }
        XCTAssertEqual(try count(db, "track"), 4)
        XCTAssertEqual(try db.tracks(ofAlbum: "al0").count, 1)
    }

    func testRecommendedKind() async throws {
        let db = try AppDatabase.inMemory()
        let clock = Clock()
        let start = clock.now
        let sync = LibrarySync(db: db, source: FakeLibrarySource(tracks: 1), now: { clock.now })
        var kind = try await sync.recommendedKind()
        XCTAssertEqual(kind, .full)
        try await sync.run(.full)
        clock.now = start.addingTimeInterval(86_400)
        kind = try await sync.recommendedKind()
        XCTAssertEqual(kind, .delta)
        clock.now = start.addingTimeInterval(8 * 86_400)
        kind = try await sync.recommendedKind()
        XCTAssertEqual(kind, .full)
    }

    func testMappingTrack() {
        let dto = BaseItemDTO(id: "t1", name: "Jòga", sortName: nil, albumArtist: "Björk", albumArtists: nil,
                              artistItems: [.init(id: "a1", name: "Björk"), .init(id: "a2", name: "Guest")],
                              albumId: "al1", indexNumber: 3, parentIndexNumber: 1, runTimeTicks: 2_400_000_000,
                              productionYear: nil, dateCreated: nil, container: "flac", imageTags: nil)
        let track = TrackRecord(dto)
        XCTAssertEqual(track.artistNames, "Björk, Guest")
        XCTAssertEqual(track.durationSeconds, 240)
        XCTAssertEqual(track.trackNumber, 3)
        XCTAssertEqual(track.discNumber, 1)
    }
}

final class LibrarySyncSafetyTests: XCTestCase {
    func testSkippedItemsAreNotPruned() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakeLibrarySource(tracks: 5)
        let sync = LibrarySync(db: db, source: source)
        try await sync.run(.full)
        await source.setSkipped(["t2"])
        try await sync.run(.full)
        let ids = try await db.writer.read { try String.fetchAll($0, sql: "SELECT id FROM track ORDER BY id") }
        XCTAssertEqual(ids, ["t0", "t1", "t2", "t3", "t4"])
    }

    func testClaimOwnerErasesAnotherAccountsLibrary() async throws {
        let db = try AppDatabase.inMemory()
        try await db.claim(owner: "srv1/u1")
        try await LibrarySync(db: db, source: FakeLibrarySource(tracks: 3)).run(.full)
        try await db.claim(owner: "srv1/u1")
        var count = try await db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM track") }
        XCTAssertEqual(count, 3)
        try await db.claim(owner: "srv2/u9")
        count = try await db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM track") }
        XCTAssertEqual(count, 0)
        XCTAssertNil(try db.syncState().lastFullSync)
    }
}
