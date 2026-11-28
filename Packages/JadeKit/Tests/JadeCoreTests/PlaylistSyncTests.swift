import XCTest
import GRDB
import JellyfinKit
@testable import JadeCore

actor FakePlaylistSource: PlaylistSource {
    var lists: [BaseItemDTO]
    var items: [String: [BaseItemDTO]]
    var fail = false
    init(lists: [BaseItemDTO], items: [String: [BaseItemDTO]]) { self.lists = lists; self.items = items }
    func set(lists: [BaseItemDTO], items: [String: [BaseItemDTO]]) { self.lists = lists; self.items = items }
    func setFail(_ v: Bool) { fail = v }

    func playlists() async throws -> [BaseItemDTO] {
        if fail { throw JellyfinError.serverUnreachable }
        return lists
    }
    func playlistItems(playlistId: String, startIndex: Int, limit: Int) async throws -> ItemsPage {
        let all = items[playlistId] ?? []
        let slice = Array(all.dropFirst(startIndex).prefix(limit))
        return ItemsPage(items: slice, totalRecordCount: all.count, startIndex: startIndex)
    }
}

final class PlaylistSyncTests: XCTestCase {
    func track(_ id: String) -> BaseItemDTO { BaseItemDTO(id: id, name: "Song \(id)", albumId: "al1", type: "Audio") }

    func testSyncStoresPlaylistsInOrderAndPages() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakePlaylistSource(
            lists: [BaseItemDTO(id: "p1", name: "Estate", imageTags: ["Primary": "x"]), BaseItemDTO(id: "p2", name: "Autunno")],
            items: ["p1": [track("t3"), track("t1"), BaseItemDTO(id: "v1", name: "Video", type: "Video"), track("t2")], "p2": []])
        try await PlaylistSync(db: db, source: source, pageSize: 2).run()

        var it = db.observePlaylists().makeAsyncIterator()
        let lists = try await it.next()
        XCTAssertEqual(lists?.map(\.name), ["Autunno", "Estate"])
        XCTAssertEqual(lists?.last?.imageTag, "x")
        XCTAssertEqual(try db.tracks(ofPlaylist: "p1").map(\.id), ["t3", "t1", "t2"])
        XCTAssertEqual(try db.playlist(id: "p1")?.trackCount, 3)
        // Tracks only known through a playlist are stored too.
        XCTAssertEqual(try db.track(id: "t3")?.name, "Song t3")
    }

    func testDeletedPlaylistsAndItemsAreRemoved() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakePlaylistSource(lists: [BaseItemDTO(id: "p1", name: "A"), BaseItemDTO(id: "p2", name: "B")],
                                        items: ["p1": [track("t1"), track("t2")], "p2": [track("t1")]])
        try await PlaylistSync(db: db, source: source).run()
        await source.set(lists: [BaseItemDTO(id: "p1", name: "A")], items: ["p1": [track("t2")]])
        try await PlaylistSync(db: db, source: source).run()
        XCTAssertNil(try db.playlist(id: "p2"))
        XCTAssertEqual(try db.tracks(ofPlaylist: "p1").map(\.id), ["t2"])
        XCTAssertEqual(try db.tracks(ofPlaylist: "p2").map(\.id), [])
    }

    func testFailureKeepsExistingPlaylists() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakePlaylistSource(lists: [BaseItemDTO(id: "p1", name: "A")], items: ["p1": [track("t1")]])
        try await PlaylistSync(db: db, source: source).run()
        await source.setFail(true)
        do { try await PlaylistSync(db: db, source: source).run(); XCTFail("expected error") } catch {}
        XCTAssertEqual(try db.tracks(ofPlaylist: "p1").map(\.id), ["t1"])
    }

    func testSearchFindsPlaylistsAndEraseClearsThem() async throws {
        let db = try AppDatabase.inMemory()
        let source = FakePlaylistSource(lists: [BaseItemDTO(id: "p1", name: "Estate 2026")], items: ["p1": [track("t1")]])
        try await PlaylistSync(db: db, source: source).run()
        XCTAssertEqual(try db.search("estate").playlists.map(\.id), ["p1"])
        try await db.eraseLibrary()
        XCTAssertNil(try db.playlist(id: "p1"))
        XCTAssertEqual(try db.tracks(ofPlaylist: "p1").count, 0)
    }
}
