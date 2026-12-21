import XCTest
import GRDB
@testable import JadeCore

final class LocalMixesTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }()

    func date(_ day: Int, _ hour: Int, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    func library(_ db: AppDatabase, songs: Int = 40) async throws {
        try await db.writer.write { db in
            for i in 0..<songs {
                try TrackRecord(id: "t\(i)", name: "Brano \(i)", albumId: "al\(i % 5)", albumArtistName: "Artista \(i % 5)",
                                isFavorite: i % 3 == 0, playCount: i < 20 ? 20 - i : 0).insert(db)
            }
        }
    }

    func testTitlesFollowTheDay() {
        XCTAssertEqual(MixCalendar.title(for: date(21, 21), calendar: calendar), "Lunedì sera")
        XCTAssertEqual(MixCalendar.title(for: date(22, 8), calendar: calendar), "Martedì mattina")
        XCTAssertEqual(MixCalendar.title(for: date(22, 2), calendar: calendar), "Lunedì notte", "after midnight it is still the night before")
        XCTAssertEqual(MixCalendar.daySeed(for: date(21, 10), calendar: calendar), MixCalendar.daySeed(for: date(22, 3), calendar: calendar))
        XCTAssertNotEqual(MixCalendar.daySeed(for: date(21, 10), calendar: calendar), MixCalendar.daySeed(for: date(22, 10), calendar: calendar))
    }

    func testDailyMixStartsFromWhatYouPlayAtThisTime() async throws {
        let db = try AppDatabase.inMemory()
        try await library(db)
        // t30 and t31 are played only in the evening, t32 only in the morning.
        for day in 1...6 {
            try await db.recordPlay(trackId: "t30", at: date(day, 21))
            try await db.recordPlay(trackId: "t31", at: date(day, 20))
            try await db.recordPlay(trackId: "t32", at: date(day, 9))
        }
        let mixes = try db.localMixes(now: date(21, 21), calendar: calendar)
        let daily = try XCTUnwrap(mixes.first)
        XCTAssertEqual(daily.kind, .daily)
        XCTAssertEqual(daily.title, "Lunedì sera")
        let ids = daily.songs.map(\.id)
        XCTAssertTrue(ids.contains("t30") && ids.contains("t31"))
        XCTAssertEqual(daily.songs.first { $0.id == "t30" }?.reason, "Lo ascolti spesso la sera")
        XCTAssertEqual(Set(ids).count, ids.count, "no song twice")
        XCTAssertLessThanOrEqual(ids.count, 30)

        // Same day, same mix; the next day it changes.
        let again = try db.localMixes(now: date(21, 22), calendar: calendar)
        XCTAssertEqual(again.first?.songs.map(\.id), ids)
        let tomorrow = try db.localMixes(now: date(22, 21), calendar: calendar)
        XCTAssertNotEqual(tomorrow.first?.songs.map(\.id), ids)
    }

    func testTopRediscoverAndLiked() async throws {
        let db = try AppDatabase.inMemory()
        try await library(db)
        // t0 was played recently: it is not one to rediscover.
        try await db.recordPlay(trackId: "t0", at: date(20, 12))
        let mixes = try db.localMixes(now: date(21, 21), calendar: calendar)
        let top = try XCTUnwrap(mixes.first { $0.kind == .top })
        XCTAssertEqual(top.songs.first?.id, "t0")
        let rediscover = try XCTUnwrap(mixes.first { $0.kind == .rediscover })
        XCTAssertFalse(rediscover.songs.contains { $0.id == "t0" })
        XCTAssertTrue(rediscover.songs.allSatisfy { $0.track.playCount >= 3 })
        let liked = try XCTUnwrap(mixes.first { $0.kind == .liked })
        XCTAssertTrue(liked.songs.allSatisfy(\.track.isFavorite))
    }

    func testSmallLibraryMakesNoEmptyMixes() async throws {
        let db = try AppDatabase.inMemory()
        try await library(db, songs: 4)
        XCTAssertTrue(try db.localMixes(now: date(21, 21), calendar: calendar).isEmpty)
    }
}
