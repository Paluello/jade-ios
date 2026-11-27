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

/// Jellyfin can hold two artist entities with the same name; albums may point at the one
/// `/Artists/AlbumArtists` does not return. Those albums must show under the visible namesake.
final class DuplicateArtistTests: XCTestCase {
    struct Source: LibrarySource {
        func page(kind: ItemKind, startIndex: Int, limit: Int, since: Date?) async throws -> ItemsPage {
            switch kind {
            case .artist:
                return ItemsPage(items: [BaseItemDTO(id: "visible", name: "Yellow House"), BaseItemDTO(id: "other", name: "Big Thief")],
                                 totalRecordCount: 2, startIndex: 0)
            case .album:
                let a = BaseItemDTO(id: "al1", name: "Better Views", albumArtist: "Yellow House",
                                    albumArtists: [.init(id: "ghost", name: "yellow  house")])
                let b = BaseItemDTO(id: "al2", name: "Elsewhere", albumArtist: "Someone",
                                    albumArtists: [.init(id: "ghost2", name: "Someone")])
                return ItemsPage(items: [a, b], totalRecordCount: 2, startIndex: 0)
            case .track:
                return ItemsPage(items: [], totalRecordCount: 0, startIndex: 0)
            }
        }
    }

    func testAlbumOfUnknownArtistIdShowsUnderNamesake() async throws {
        let db = try AppDatabase.inMemory()
        try await LibrarySync(db: db, source: Source()).run(.full)
        XCTAssertEqual(try db.albums(ofArtist: "visible").map(\.id), ["al1"])
        XCTAssertEqual(try db.albums(ofArtist: "other").map(\.id), [])
        var iterator = db.observeAlbums(ofArtist: "visible").makeAsyncIterator()
        let observed = try await iterator.next()?.map(\.id)
        XCTAssertEqual(observed, ["al1"])
    }

    func testNameKeyNormalizes() {
        XCTAssertEqual(ArtistNameKey.make(" Yellow  House "), ArtistNameKey.make("yellow house"))
        XCTAssertEqual(ArtistNameKey.make("Brunori Sas"), ArtistNameKey.make("Brunori SAS"))
        XCTAssertEqual(ArtistNameKey.make("Sigur Rós"), ArtistNameKey.make("Sigur Ros"))
        XCTAssertEqual(ArtistNameKey.make("Jay‐Z"), ArtistNameKey.make("Jay-Z"))
        XCTAssertNotEqual(ArtistNameKey.make("Yellow House"), ArtistNameKey.make("Yellow Houses"))
    }
}
