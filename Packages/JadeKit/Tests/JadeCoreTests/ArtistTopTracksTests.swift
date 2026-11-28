import XCTest
import GRDB
import JellyfinKit
@testable import JadeCore

final class ArtistTopTracksTests: XCTestCase {
    func seeded() async throws -> AppDatabase {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try ArtistRecord(id: "a1", name: "Big Thief", sortName: "big thief").insert(db)
            try ArtistRecord(id: "a2", name: "Other", sortName: "other").insert(db)
            try AlbumRecord(id: "al1", name: "Dragon", sortName: "dragon", albumArtistId: "a1", albumArtistName: "Big Thief").insert(db)
            try AlbumRecord(id: "al2", name: "X", sortName: "x", albumArtistId: "a2", albumArtistName: "Other").insert(db)
            try TrackRecord(id: "t1", name: "Certainty", albumId: "al1", albumArtistName: "Big Thief", playCount: 2).insert(db)
            try TrackRecord(id: "t2", name: "Change", albumId: "al1", albumArtistName: "Big Thief", playCount: 9).insert(db)
            try TrackRecord(id: "t3", name: "Simulation", albumId: "al1", albumArtistName: "Big Thief", isFavorite: true).insert(db)
            try TrackRecord(id: "t4", name: "Single", albumId: nil, albumArtistName: nil, artistNames: "Big Thief").insert(db)
            try TrackRecord(id: "t5", name: "Not theirs", albumId: "al2", albumArtistName: "Other", playCount: 50).insert(db)
        }
        return db
    }

    func testTopTracksOrderByPlaysThenLikes() async throws {
        let db = try await seeded()
        // Local plays add to the server's count.
        for _ in 0..<8 { try await db.recordPlay(trackId: "t1") }
        XCTAssertEqual(try db.topTracks(ofArtist: "a1", limit: 10).map(\.id), ["t1", "t2", "t3", "t4"])
        XCTAssertEqual(try db.topTracks(ofArtist: "a1", limit: 2).map(\.id), ["t1", "t2"])
    }

    func testPlayCountIsSynced() {
        let dto = BaseItemDTO(id: "t9", name: "A", userData: UserItemData(isFavorite: false, playCount: 7))
        XCTAssertEqual(TrackRecord(dto).playCount, 7)
    }
}
