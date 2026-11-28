import XCTest
import GRDB
@testable import JadeCore

final class AppDatabaseTests: XCTestCase {
    func testMigrationCreatesTables() throws {
        let db = try AppDatabase.inMemory()
        try db.writer.read { db in
            for table in ["artist", "album", "track", "syncState"] {
                XCTAssertTrue(try db.tableExists(table), table)
            }
        }
    }

    func testTracksOrderedByDiscThenTrack() throws {
        let db = try AppDatabase.inMemory()
        try db.writer.write { db in
            try AlbumRecord(id: "al", name: "Album", sortName: "album").insert(db)
            try TrackRecord(id: "t3", name: "C", albumId: "al", discNumber: 2, trackNumber: 1).insert(db)
            try TrackRecord(id: "t2", name: "B", albumId: "al", discNumber: 1, trackNumber: 2).insert(db)
            try TrackRecord(id: "t1", name: "A", albumId: "al", discNumber: 1, trackNumber: 1).insert(db)
        }
        XCTAssertEqual(try db.tracks(ofAlbum: "al").map(\.id), ["t1", "t2", "t3"])
    }

    func testDeletingAlbumKeepsTracks() throws {
        let db = try AppDatabase.inMemory()
        try db.writer.write { db in
            try AlbumRecord(id: "al", name: "Album", sortName: "album").insert(db)
            try TrackRecord(id: "t1", name: "A", albumId: "al", discNumber: 1, trackNumber: 1).insert(db)
            _ = try AlbumRecord.deleteOne(db, key: "al")
        }
        let count = try db.writer.read { try TrackRecord.fetchCount($0) }
        XCTAssertEqual(count, 1)
    }

    func testAlbumsOfArtistSortedByName() throws {
        let db = try AppDatabase.inMemory()
        try db.writer.write { db in
            try ArtistRecord(id: "ar", name: "Björk", sortName: "björk").insert(db)
            try AlbumRecord(id: "b", name: "Vespertine", sortName: "vespertine", albumArtistId: "ar").insert(db)
            try AlbumRecord(id: "a", name: "Homogenic", sortName: "homogenic", albumArtistId: "ar").insert(db)
            try AlbumRecord(id: "x", name: "Other", sortName: "other", albumArtistId: "zz").insert(db)
        }
        XCTAssertEqual(try db.albums(ofArtist: "ar").map(\.id), ["a", "b"])
    }

    func testUnicodeNamesRoundTrip() throws {
        let db = try AppDatabase.inMemory()
        try db.writer.write { db in
            try ArtistRecord(id: "1", name: "Sigur Rós", sortName: "sigur rós").insert(db)
            try ArtistRecord(id: "2", name: "坂本龍一", sortName: "坂本龍一").insert(db)
        }
        let names = try db.writer.read { try ArtistRecord.order(Column("id")).fetchAll($0).map(\.name) }
        XCTAssertEqual(names, ["Sigur Rós", "坂本龍一"])
    }

    func testOnDiskCreatesDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Jade")
        let db = try AppDatabase.onDisk(at: dir.appendingPathComponent("library.sqlite"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        try db.writer.read { XCTAssertTrue(try $0.tableExists("track")) }
    }
}
