import XCTest
import GRDB
import JellyfinKit
@testable import JadeCore

private final class FakeLyrics: LyricsSource, @unchecked Sendable {
    let lock = NSLock()
    var asked: [String] = []
    let answers: [String: Result<Lyrics?, Error>]

    init(_ answers: [String: Result<Lyrics?, Error>]) { self.answers = answers }

    func lyrics(trackId: String) async throws -> Lyrics? {
        lock.withLock { asked.append(trackId) }
        return try (answers[trackId] ?? .success(nil)).get()
    }
}

private func plain(_ lines: String...) -> Lyrics {
    Lyrics(lines: lines.map { .init(text: $0, start: nil) }, isSynced: false)
}

final class LyricsIndexTests: XCTestCase {
    func seed(_ db: AppDatabase) async throws {
        try await db.writer.write { db in
            try TrackRecord(id: "t1", name: "Bella ciao", hasLyrics: true).insert(db)
            try TrackRecord(id: "t2", name: "Marte", hasLyrics: nil).insert(db)
            try TrackRecord(id: "t3", name: "Strumentale", hasLyrics: false).insert(db)
            try TrackRecord(id: "t4", name: "Perché", hasLyrics: true).insert(db)
        }
    }

    func testIndexerFetchesOnlySongsThatMayHaveLyrics() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        let source = FakeLyrics([
            "t1": .success(plain("Una mattina mi son svegliato", "o bella ciao")),
            "t2": .success(plain("Sulla strada per Marte")),
            "t4": .failure(JellyfinError.http(500)),
        ])
        let count = try await LyricsIndexer(db: db, source: source, batchSize: 2).run()
        XCTAssertEqual(count, 3)
        XCTAssertEqual(Set(source.asked), ["t1", "t2", "t4"], "never asks songs Jellyfin says have no lyrics")
        XCTAssertEqual(try db.lyricsCount(), 2)
        XCTAssertEqual(try db.storedLyrics(trackId: "t1")??.lines.last?.text, "o bella ciao")
        XCTAssertEqual(try db.storedLyrics(trackId: "t4"), .some(nil), "an error counts as no lyrics")
        XCTAssertNil(try db.storedLyrics(trackId: "t3"))

        // A second run asks nothing.
        let again = FakeLyrics([:])
        try await LyricsIndexer(db: db, source: again).run()
        XCTAssertEqual(again.asked, [])
    }

    func testEmptySongWithLyricsIsAskedAgainAfterAWeek() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        let start = Date(timeIntervalSince1970: 1_000_000)
        try await LyricsIndexer(db: db, source: FakeLyrics([:]), now: { start }).run()
        let later = FakeLyrics([:])
        try await LyricsIndexer(db: db, source: later, now: { start.addingTimeInterval(8 * 24 * 3600) }).run()
        XCTAssertEqual(Set(later.asked), ["t1", "t4"], "only songs Jellyfin says have lyrics")
    }

    func testForgottenLyricsAreFetchedAgain() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        try await LyricsIndexer(db: db, source: FakeLyrics(["t1": .success(plain("vecchio testo"))])).run()
        try await db.writer.write { db in try db.execute(sql: "UPDATE track SET hasLyrics = 0 WHERE id = 't3'") }
        // Jade-Server replaced t1's lyrics and added t3's: both are asked again, even if t3 had none.
        try await db.forgetLyrics(trackIds: ["t1", "t3"])
        XCTAssertNil(try db.storedLyrics(trackId: "t1"))
        let again = FakeLyrics(["t1": .success(plain("testo giusto")), "t3": .success(plain("nuovo"))])
        try await LyricsIndexer(db: db, source: again).run()
        XCTAssertEqual(Set(again.asked), ["t1", "t3"])
        XCTAssertEqual(try db.storedLyrics(trackId: "t1")??.lines.first?.text, "testo giusto")
    }

    func testIndexerStopsWhenServerIsUnreachable() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        let source = FakeLyrics(["t1": .failure(JellyfinError.serverUnreachable), "t2": .failure(JellyfinError.serverUnreachable),
                                 "t4": .failure(JellyfinError.serverUnreachable)])
        do {
            try await LyricsIndexer(db: db, source: source).run()
            XCTFail("should stop")
        } catch JellyfinError.serverUnreachable {}
        XCTAssertNil(try db.storedLyrics(trackId: "t1"), "nothing recorded, so it is asked again later")
    }

    func testSearchFindsSongsByLyricsWithTheMatchingLine() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        try await db.saveLyrics(plain("Una mattina mi son svegliato", "O bella ciao"), trackId: "t1")
        try await db.saveLyrics(plain("Sulla strada per Marte", "e perche no"), trackId: "t2")
        try await db.saveLyrics(plain("La mattina presto"), trackId: "t3")

        let r = try db.search("MATTINA")
        XCTAssertEqual(r.lyricMatches.map(\.id), ["t1"], "songs Jellyfin says have no lyrics are left out")
        XCTAssertEqual(r.lyricMatches.first?.line, "Una mattina mi son svegliato")

        let accents = try db.search("perché")
        XCTAssertEqual(accents.tracks.map(\.id), ["t4"])
        XCTAssertEqual(accents.lyricMatches.map(\.id), ["t2"], "accents and case don't matter")
        XCTAssertEqual(accents.lyricMatches.first?.line, "e perche no")

        let title = try db.search("marte")
        XCTAssertEqual(title.tracks.map(\.id), ["t2"])
        XCTAssertEqual(title.lyricMatches, [], "a song found by title is not repeated")

        XCTAssertEqual(try db.search("ma").lyricMatches, [], "too short to look inside lyrics")
    }

    func testStoredLyricsKeepTimes() async throws {
        let db = try AppDatabase.inMemory()
        try await seed(db)
        let synced = Lyrics(lines: [.init(text: "Uno", start: 0), .init(text: "Due", start: 5)], isSynced: true)
        try await db.saveLyrics(synced, trackId: "t1")
        XCTAssertEqual(try db.storedLyrics(trackId: "t1"), .some(synced))
    }

    func testHasLyricsComesFromJellyfin() throws {
        let json = #"{"Id":"x","Name":"Song","HasLyrics":true}"#
        let dto = try JSONDecoder().decode(BaseItemDTO.self, from: Data(json.utf8))
        XCTAssertEqual(TrackRecord(dto).hasLyrics, true)
    }
}
