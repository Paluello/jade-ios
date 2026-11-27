import XCTest
@testable import JadeCore

final class LibraryQueriesTests: XCTestCase {
    func testObserveAlbumsEmitsInitialAndUpdatedValues() async throws {
        let db = try AppDatabase.inMemory()
        var iterator = db.observeAlbums().makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first?.count, 0)
        try await db.writer.write { try AlbumRecord(id: "a", name: "B side", sortName: "b side").insert($0) }
        var latest = try await iterator.next()
        while latest?.count == 0 { latest = try await iterator.next() }
        XCTAssertEqual(latest?.map(\.id), ["a"])
    }

    func testObserveArtistsSortedBySortName() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try ArtistRecord(id: "2", name: "Zeta", sortName: "zeta").insert(db)
            try ArtistRecord(id: "1", name: "Alfa", sortName: "alfa").insert(db)
        }
        var iterator = db.observeArtists().makeAsyncIterator()
        let names = try await iterator.next()?.map(\.name)
        XCTAssertEqual(names, ["Alfa", "Zeta"])
    }

    func testObserveTracksOfAlbum() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try TrackRecord(id: "t2", name: "Two", albumId: "al", discNumber: 1, trackNumber: 2).insert(db)
            try TrackRecord(id: "t1", name: "One", albumId: "al", discNumber: 1, trackNumber: 1).insert(db)
            try TrackRecord(id: "x", name: "Other", albumId: "zz").insert(db)
        }
        var iterator = db.observeTracks(ofAlbum: "al").makeAsyncIterator()
        let ids = try await iterator.next()?.map(\.id)
        XCTAssertEqual(ids, ["t1", "t2"])
    }
}
