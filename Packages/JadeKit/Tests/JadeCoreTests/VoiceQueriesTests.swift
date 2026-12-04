import XCTest
import GRDB
@testable import JadeCore

final class VoiceQueriesTests: XCTestCase {
    func seed(_ db: AppDatabase) async throws {
        try await db.writer.write { db in
            try ArtistRecord(id: "a1", name: "The Smiths", sortName: "smiths").insert(db)
            try ArtistRecord(id: "a2", name: "Fleetwood Mac", sortName: "fleetwood mac").insert(db)
            try AlbumRecord(id: "al1", name: "The Queen Is Dead", sortName: "queen", albumArtistId: "a1", albumArtistName: "The Smiths",
                            year: 1986, dateCreated: Date(timeIntervalSince1970: 100)).insert(db)
            try AlbumRecord(id: "al2", name: "Hatful of Hollow", sortName: "hatful", albumArtistId: "a1", albumArtistName: "The Smiths",
                            year: 1984, dateCreated: Date(timeIntervalSince1970: 300)).insert(db)
            try AlbumRecord(id: "al3", name: "Rumours", sortName: "rumours", albumArtistId: "a2", albumArtistName: "Fleetwood Mac",
                            year: 1977, dateCreated: Date(timeIntervalSince1970: 200)).insert(db)
            try TrackRecord(id: "t1", name: "Bigmouth Strikes Again", albumId: "al1", albumArtistName: "The Smiths", trackNumber: 2).insert(db)
            try TrackRecord(id: "t2", name: "The Queen Is Dead", albumId: "al1", albumArtistName: "The Smiths", trackNumber: 1).insert(db)
            try TrackRecord(id: "t3", name: "William, It Was Really Nothing", albumId: "al2", albumArtistName: "The Smiths", trackNumber: 1).insert(db)
            try TrackRecord(id: "t4", name: "Dreams", albumId: "al3", albumArtistName: "Fleetwood Mac", trackNumber: 2, isFavorite: true).insert(db)
            try PlaylistRecord(id: "p1", name: "Dreams in auto", sortName: "dreams in auto", trackCount: 1).insert(db)
            try db.execute(sql: "INSERT INTO play (trackId, playedAt) VALUES ('t4', ?), ('t4', ?)", arguments: [Date(), Date()])
        }
    }

    func testExactAlbumBeatsSongWithSameName() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.voiceMatch("the queen is dead"), .album(try XCTUnwrap(db.album(id: "al1"))))
    }

    func testExactSongBeatsPlaylistContainingIt() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.voiceMatch("Dreams"), .track(try XCTUnwrap(db.track(id: "t4"))))
    }

    func testArtistIgnoringCase() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        guard case .artist(let artist) = try db.voiceMatch("the smiths") else { return XCTFail("expected an artist") }
        XCTAssertEqual(artist.id, "a1")
    }

    func testPartialNameFindsAlbum() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        guard case .album(let album) = try db.voiceMatch("hatful") else { return XCTFail("expected an album") }
        XCTAssertEqual(album.id, "al2")
        XCTAssertNil(try db.voiceMatch("nessun risultato"))
    }

    func testArtistTracksFromOldestAlbum() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.tracks(ofArtist: "a1").map(\.id), ["t3", "t2", "t1"])
    }

    func testVoiceAlbumsMostPlayedFirstThenNewest() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.voiceAlbums(limit: 3).map(\.id), ["al3", "al2", "al1"])
        XCTAssertEqual(try db.voiceArtists(limit: 5).map(\.id), ["a2", "a1"])
        XCTAssertEqual(try db.likedTracks().map(\.id), ["t4"])
        XCTAssertEqual(try db.playlists().map(\.id), ["p1"])
    }

    func testVoiceKeyDropsAccentsAndPunctuation() {
        XCTAssertEqual(AppDatabase.voiceKey("  Perché, Perché?  "), "perche perche")
    }
}
