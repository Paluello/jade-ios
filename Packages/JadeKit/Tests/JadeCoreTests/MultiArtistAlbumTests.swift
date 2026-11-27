import XCTest
import GRDB
import JellyfinKit
@testable import JadeCore

/// Albums credited to several album artists (e.g. "A & B") must show under each of them.
final class MultiArtistAlbumTests: XCTestCase {
    struct Source: LibrarySource {
        func page(kind: ItemKind, startIndex: Int, limit: Int, since: Date?) async throws -> ItemsPage {
            switch kind {
            case .artist:
                return ItemsPage(items: [BaseItemDTO(id: "a1", name: "A"), BaseItemDTO(id: "a2", name: "B")], totalRecordCount: 2, startIndex: 0)
            case .album:
                let album = BaseItemDTO(id: "al1", name: "Duet", albumArtist: "A & B",
                                        albumArtists: [.init(id: "a1", name: "A"), .init(id: "a2", name: "B")])
                return ItemsPage(items: [album], totalRecordCount: 1, startIndex: 0)
            case .track:
                return ItemsPage(items: [], totalRecordCount: 0, startIndex: 0)
            }
        }
    }

    func testAlbumShowsUnderEveryAlbumArtist() async throws {
        let db = try AppDatabase.inMemory()
        try await LibrarySync(db: db, source: Source()).run(.full)
        XCTAssertEqual(try db.albums(ofArtist: "a1").map(\.id), ["al1"])
        XCTAssertEqual(try db.albums(ofArtist: "a2").map(\.id), ["al1"])
        var iterator = db.observeAlbums(ofArtist: "a2").makeAsyncIterator()
        let observed = try await iterator.next()?.map(\.id)
        XCTAssertEqual(observed, ["al1"])
    }
}
