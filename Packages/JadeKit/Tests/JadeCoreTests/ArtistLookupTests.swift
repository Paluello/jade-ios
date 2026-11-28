import XCTest
import GRDB
@testable import JadeCore

final class ArtistLookupTests: XCTestCase {
    func seeded() async throws -> AppDatabase {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try ArtistRecord(id: "a1", name: "Big Thief", sortName: "big thief").insert(db)
            try ArtistRecord(id: "a2", name: "Yellow House", sortName: "yellow house").insert(db)
            try AlbumRecord(id: "al1", name: "Dragon", sortName: "dragon", albumArtistId: "a1", albumArtistName: "Big Thief").insert(db)
            // Album artist id Jellyfin never listed: found by name.
            try AlbumRecord(id: "al2", name: "Live", sortName: "live", albumArtistId: "ghost", albumArtistName: "yellow  house").insert(db)
            try AlbumRecord(id: "al3", name: "Misc", sortName: "misc", albumArtistId: nil, albumArtistName: "Nobody").insert(db)
            try TrackRecord(id: "t1", name: "Certainty", albumId: "al1", albumArtistName: "Big Thief").insert(db)
            try TrackRecord(id: "t2", name: "Single", albumId: nil, albumArtistName: nil, artistNames: "Yellow House, Other").insert(db)
        }
        return db
    }

    func testArtistOfAlbumById() async throws {
        let db = try await seeded()
        XCTAssertEqual(try db.artist(forAlbum: "al1")?.id, "a1")
    }

    func testArtistOfAlbumByNameWhenIdUnknown() async throws {
        let db = try await seeded()
        XCTAssertEqual(try db.artist(forAlbum: "al2")?.id, "a2")
        XCTAssertNil(try db.artist(forAlbum: "al3"))
    }

    func testArtistOfTrack() async throws {
        let db = try await seeded()
        XCTAssertEqual(try db.artist(forTrack: "t1")?.id, "a1")
        XCTAssertEqual(try db.artist(forTrack: "t2")?.id, "a2")
    }
}
