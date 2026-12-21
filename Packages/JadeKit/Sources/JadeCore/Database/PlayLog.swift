import Foundation
import GRDB

/// When a play counts as "listened" and when it is a skip. The same rule as ListenBrainz and Last.fm:
/// at least 30 seconds, and half the song or 4 minutes, whichever comes first.
public enum PlayRules {
    public static let minimumSeconds: Double = 30
    public static let enoughSeconds: Double = 240

    public static func isCounted(secondsPlayed: Double, durationSeconds: Double?) -> Bool {
        guard secondsPlayed >= minimumSeconds else { return false }
        guard let duration = durationSeconds, duration > 0 else { return secondsPlayed >= enoughSeconds }
        return secondsPlayed >= min(enoughSeconds, duration / 2)
    }

    /// A skip is the person moving on within the first 30 seconds. A song that simply ends is never a skip.
    public static func isSkip(secondsPlayed: Double, endedByUser: Bool) -> Bool {
        endedByUser && secondsPlayed < minimumSeconds
    }
}

/// A finished play waiting to reach Jellyfin or Jade-Server.
public struct PendingPlay: Codable, FetchableRecord, Sendable, Equatable {
    public var id: Int64
    public var trackId: String
    public var playedAt: Date
    public var secondsPlayed: Double
    public var durationSeconds: Double?
    public var skipped: Bool
    /// Where the play started from, such as "mix:<id>". Nil for everything else.
    public var context: String?

    public init(id: Int64, trackId: String, playedAt: Date, secondsPlayed: Double, durationSeconds: Double?, skipped: Bool,
                context: String? = nil) {
        self.id = id; self.trackId = trackId; self.playedAt = playedAt
        self.secondsPlayed = secondsPlayed; self.durationSeconds = durationSeconds; self.skipped = skipped
        self.context = context
    }
}

extension AppDatabase {
    /// A song starts: the row exists at once (so a closed app loses little), but Home's "recently played"
    /// ignores it until the song counts as listened (see `PlayRules`): a skip or a few seconds never show there.
    @discardableResult
    public func startPlay(trackId: String, durationSeconds: Double?, context: String? = nil, at date: Date = Date()) async throws -> Int64 {
        try await writer.write { db in
            try db.execute(sql: "INSERT INTO play (trackId, playedAt, durationSeconds, context) VALUES (?, ?, ?, ?)",
                           arguments: [trackId, date, durationSeconds, context])
            return db.lastInsertedRowID
        }
    }

    /// Saves how long the song has been listened to so far, so a closed app loses little. Once the song
    /// passes the listened threshold the play counts at once, so its album joins "recently played" mid-song.
    public func updatePlay(id: Int64, secondsPlayed: Double) async throws {
        try await writer.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT durationSeconds, counted FROM play WHERE id = ? AND endedAt IS NULL", arguments: [id]) else { return }
            let duration: Double? = row["durationSeconds"]
            let alreadyCounted: Bool = row["counted"]
            let counted = alreadyCounted || PlayRules.isCounted(secondsPlayed: secondsPlayed, durationSeconds: duration)
            try db.execute(sql: "UPDATE play SET secondsPlayed = ?, counted = ? WHERE id = ?", arguments: [secondsPlayed, counted, id])
        }
    }

    /// The song stopped: decides whether it counts and whether it was a skip.
    public func finishPlay(id: Int64, secondsPlayed: Double, endedByUser: Bool, at date: Date = Date()) async throws {
        try await writer.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT durationSeconds FROM play WHERE id = ? AND endedAt IS NULL", arguments: [id]) else { return }
            let duration: Double? = row["durationSeconds"]
            try db.execute(sql: "UPDATE play SET secondsPlayed = ?, endedAt = ?, skipped = ?, counted = ? WHERE id = ?", arguments: [
                secondsPlayed, date,
                PlayRules.isSkip(secondsPlayed: secondsPlayed, endedByUser: endedByUser),
                PlayRules.isCounted(secondsPlayed: secondsPlayed, durationSeconds: duration),
                id,
            ])
        }
    }

    /// Closes plays left open when the app was closed mid-song, with the last length saved.
    public func closeOpenPlays() async throws {
        try await writer.write { db in
            let open = try Row.fetchAll(db, sql: "SELECT id, playedAt, secondsPlayed, durationSeconds FROM play WHERE endedAt IS NULL")
            for row in open {
                let seconds: Double = row["secondsPlayed"]
                let started: Date = row["playedAt"]
                let duration: Double? = row["durationSeconds"]
                try db.execute(sql: "UPDATE play SET endedAt = ?, counted = ? WHERE id = ?", arguments: [
                    started.addingTimeInterval(seconds),
                    PlayRules.isCounted(secondsPlayed: seconds, durationSeconds: duration),
                    row["id"] as Int64,
                ])
            }
        }
    }

    /// Plays that count and that Jellyfin doesn't know about yet, oldest first.
    public func playsForJellyfin(limit: Int) throws -> [PendingPlay] {
        try writer.read { db in
            try PendingPlay.fetchAll(db, sql: """
                SELECT id, trackId, playedAt, secondsPlayed, durationSeconds, skipped FROM play
                WHERE endedAt IS NOT NULL AND counted AND NOT sentToJellyfin
                ORDER BY playedAt LIMIT ?
                """, arguments: [limit])
        }
    }

    /// Jellyfin has the play: its count is in `track.playCount` from now on (as after the next sync).
    public func markSentToJellyfin(id: Int64) async throws {
        try await writer.write { db in
            guard let trackId = try String.fetchOne(db, sql: "SELECT trackId FROM play WHERE id = ? AND NOT sentToJellyfin", arguments: [id]) else { return }
            try db.execute(sql: "UPDATE play SET sentToJellyfin = 1 WHERE id = ?", arguments: [id])
            try db.execute(sql: "UPDATE track SET playCount = playCount + 1 WHERE id = ?", arguments: [trackId])
        }
    }

    /// Every finished play not yet sent to Jade-Server, skips included: they say what you don't like.
    public func playsForServer(limit: Int) throws -> [PendingPlay] {
        try writer.read { db in
            try PendingPlay.fetchAll(db, sql: """
                SELECT id, trackId, playedAt, secondsPlayed, durationSeconds, skipped, context FROM play
                WHERE endedAt IS NOT NULL AND NOT sentToServer
                ORDER BY playedAt LIMIT ?
                """, arguments: [limit])
        }
    }

    public func markSentToServer(ids: [Int64]) async throws {
        guard !ids.isEmpty else { return }
        try await writer.write { db in
            let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
            try db.execute(sql: "UPDATE play SET sentToServer = 1 WHERE id IN (\(marks))", arguments: StatementArguments(ids))
        }
    }

    /// Songs by id, in the order given; ids not in the library are left out.
    public func tracks(ids: [String]) throws -> [TrackRecord] {
        guard !ids.isEmpty else { return [] }
        let found = try writer.read { db in try TrackRecord.filter(ids.contains(Column("id"))).fetchAll(db) }
        let byId = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byId[$0] }
    }

    /// A finished play that counts, in one step (demo library and tests).
    public func recordPlay(trackId: String, at date: Date = Date(), secondsPlayed: Double = 240) async throws {
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO play (trackId, playedAt, secondsPlayed, endedAt, counted) VALUES (?, ?, ?, ?, ?)
                """, arguments: [trackId, date, secondsPlayed, date.addingTimeInterval(secondsPlayed),
                                 PlayRules.isCounted(secondsPlayed: secondsPlayed, durationSeconds: nil)])
        }
    }
}

/// Where finished plays go. Jellyfin gets the plays that count (its play counts); Jade-Server, when
/// connected, gets every play with its length, for suggestions. Plays wait on the device until they arrive.
public protocol PlayCountDestination: Sendable {
    func markPlayed(trackId: String, at date: Date) async throws
}

public protocol PlayHistoryDestination: Sendable {
    func send(_ plays: [PendingPlay]) async throws
}

public struct PlayReporter: Sendable {
    public static let jellyfinBatch = 100
    public static let serverBatch = 500

    let db: AppDatabase

    public init(db: AppDatabase) { self.db = db }

    /// Sends what is waiting. Stops at the first failure (offline, server down): the rest waits for next time.
    public func flush(jellyfin: PlayCountDestination?, server: PlayHistoryDestination?) async {
        if let jellyfin {
            while let batch = try? db.playsForJellyfin(limit: Self.jellyfinBatch), !batch.isEmpty {
                var failed = false
                for play in batch {
                    do {
                        try await jellyfin.markPlayed(trackId: play.trackId, at: play.playedAt)
                        try await db.markSentToJellyfin(id: play.id)
                    } catch {
                        failed = true
                        break
                    }
                }
                if failed || batch.count < Self.jellyfinBatch { break }
            }
        }
        if let server {
            while let batch = try? db.playsForServer(limit: Self.serverBatch), !batch.isEmpty {
                do {
                    try await server.send(batch)
                    try await db.markSentToServer(ids: batch.map(\.id))
                } catch {
                    break
                }
                if batch.count < Self.serverBatch { break }
            }
        }
    }
}
