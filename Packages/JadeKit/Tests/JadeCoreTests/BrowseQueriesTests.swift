import XCTest
import GRDB
import JellyfinKit
@testable import JadeCore

final class BrowseQueriesTests: XCTestCase {
    func seed(_ db: AppDatabase) async throws {
        try await db.writer.write { db in
            try ArtistRecord(id: "a1", name: "Ivan Della Mea", sortName: "ivan della mea").insert(db)
            try ArtistRecord(id: "a2", name: "Ivan della Mea", sortName: "ivan della mea").insert(db)
            try ArtistRecord(id: "a3", name: "Punkreas", sortName: "punkreas").insert(db)
            try AlbumRecord(id: "al1", name: "Io so che un giorno", sortName: "io so", albumArtistId: "a2", albumArtistName: "Ivan della Mea",
                            dateCreated: Date(timeIntervalSince1970: 100)).insert(db)
            try AlbumRecord(id: "al2", name: "Paranoia e potere", sortName: "paranoia", albumArtistId: "a3", albumArtistName: "Punkreas",
                            dateCreated: Date(timeIntervalSince1970: 200)).insert(db)
            try TrackRecord(id: "t1", name: "Marte", albumId: nil, albumArtistName: "Punkreas", artistNames: "Punkreas").insert(db)
            try TrackRecord(id: "t2", name: "Canto", albumId: "al1", albumArtistName: "Ivan della Mea", isFavorite: true).insert(db)
            try TrackRecord(id: "t3", name: "Aca toro", albumId: "al2", albumArtistName: "Punkreas").insert(db)
        }
    }

    func testRoomSearchFindsArtistsAndShowsRecentAlbumsWhenEmpty() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        let byArtist = try db.roomSearch("punkreas")
        XCTAssertEqual(Set(byArtist.tracks.map(\.id)), ["t1", "t3"])
        XCTAssertEqual(byArtist.albums.map(\.id), ["al2"])
        let byTitle = try db.roomSearch("canto")
        XCTAssertEqual(byTitle.tracks.map(\.id), ["t2"])
        let empty = try db.roomSearch("  ")
        XCTAssertEqual(empty.tracks, [])
        XCTAssertEqual(empty.albums.map(\.id), ["al2", "al1"])
    }

    func testDuplicateArtistsAreMergedInList() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        var it = db.observeArtists().makeAsyncIterator()
        let names = try await it.next()?.map(\.name)
        XCTAssertEqual(names?.count, 2)
        XCTAssertEqual(names?.last, "Punkreas")
    }

    func testMergedArtistShowsAlbumsOfEveryCopy() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.albums(ofArtist: "a1").map(\.id), ["al1"])
        XCTAssertEqual(try db.albums(ofArtist: "a2").map(\.id), ["al1"])
    }

    func testLooseTracksOfArtist() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.looseTracks(ofArtist: "a3").map(\.id), ["t1"])
        XCTAssertEqual(try db.looseTracks(ofArtist: "a1").map(\.id), [])
    }

    func testLikedTracks() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        var it = db.observeLikedTracks().makeAsyncIterator()
        let ids = try await it.next()?.map(\.id)
        XCTAssertEqual(ids, ["t2"])
        try await db.setFavorite(trackId: "t3", true)
        XCTAssertEqual(try db.likedCount(), 2)
    }

    func testSearchGroupsResults() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        let r = try db.search("punk")
        XCTAssertEqual(r.artists.map(\.id), ["a3"])
        XCTAssertEqual(r.albums.map(\.id), [])
        let r2 = try db.search("  mar ")
        XCTAssertEqual(r2.tracks.map(\.id), ["t1"])
        XCTAssertTrue(try db.search("").isEmpty)
        let r3 = try db.search("della")
        XCTAssertEqual(r3.artists.count, 1, "duplicates merged in search too")
    }

    func testRecentlyAddedAndPlayedAlbums() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        var added = db.observeRecentlyAddedAlbums(limit: 10).makeAsyncIterator()
        let addedIds = try await added.next()?.map(\.id)
        XCTAssertEqual(addedIds, ["al2", "al1"])
        try await db.recordPlay(trackId: "t2", at: Date(timeIntervalSince1970: 10))
        try await db.recordPlay(trackId: "t3", at: Date(timeIntervalSince1970: 20))
        try await db.recordPlay(trackId: "t2", at: Date(timeIntervalSince1970: 30))
        var played = db.observeRecentlyPlayedAlbums(limit: 10).makeAsyncIterator()
        let playedIds = try await played.next()?.map(\.id)
        XCTAssertEqual(playedIds, ["al1", "al2"])
    }

    func testRecentlyPlayedIgnoresSkipsAndShortPlays() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        // A skip after 3 seconds and a song left playing for 10: neither album shows up.
        let skip = try await db.startPlay(trackId: "t3", durationSeconds: 200)
        try await db.finishPlay(id: skip, secondsPlayed: 3, endedByUser: true)
        let current = try await db.startPlay(trackId: "t2", durationSeconds: 200)
        try await db.updatePlay(id: current, secondsPlayed: 10)
        var iterator = db.observeRecentlyPlayedAlbums(limit: 10).makeAsyncIterator()
        let none = try await iterator.next()?.map(\.id)
        XCTAssertEqual(none, [])
        // Past half the song it counts, still playing: its album joins the shelf.
        try await db.updatePlay(id: current, secondsPlayed: 120)
        var again = db.observeRecentlyPlayedAlbums(limit: 10).makeAsyncIterator()
        let counted = try await again.next()?.map(\.id)
        XCTAssertEqual(counted, ["al1"])
        XCTAssertTrue(try db.playsForJellyfin(limit: 10).isEmpty, "an open play still waits for the end before reaching Jellyfin")
    }

    func testFavoriteSyncedFromServer() {
        let dto = BaseItemDTO(id: "t9", name: "X", userData: .init(isFavorite: true))
        XCTAssertTrue(TrackRecord(dto).isFavorite)
    }

    func testRandomTracksRespectsLimit() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        XCTAssertEqual(try db.randomTracks(limit: 2).count, 2)
        XCTAssertEqual(Set(try db.randomTracks(limit: 10).map(\.id)), ["t1", "t2", "t3"])
    }
}

final class DemoLibraryTests: XCTestCase {
    func testDemoLibraryFillsEveryScreen() async throws {
        let db = try AppDatabase.inMemory()
        try await db.seedDemoLibrary()
        XCTAssertEqual(try db.albumCount(), 6)
        XCTAssertEqual(try db.artistCount(), 6)
        XCTAssertGreaterThan(try db.likedCount(), 0)
        var played = db.observeRecentlyPlayedAlbums(limit: 10).makeAsyncIterator()
        let count = try await played.next()?.count
        XCTAssertGreaterThanOrEqual(count ?? 0, 3)
    }
}
