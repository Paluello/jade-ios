import Foundation
import GRDB
import JellyfinKit

/// Folds text for search: no case, no accents, one kind of apostrophe. "Perché" and "perche" match.
enum SearchFold {
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
    }

    /// A LIKE pattern for `term`, already folded. `%` and `_` are dropped, as in the name search.
    static func likePattern(_ term: String) -> String {
        "%" + fold(term).replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "") + "%"
    }
}

/// A song found through its lyrics, with the line that matched.
public struct LyricMatch: Sendable, Equatable, Identifiable {
    public var track: TrackRecord
    public var line: String
    public var id: String { track.id }
    public init(track: TrackRecord, line: String) { self.track = track; self.line = line }
}

/// Lyrics on the device.
extension AppDatabase {
    /// Stores the lyrics fetched for a song; `nil` records that it has none, so it is not asked again.
    public func saveLyrics(_ lyrics: Lyrics?, trackId: String, at date: Date = Date()) async throws {
        try await writer.write { db in try Self.saveLyrics(lyrics, trackId: trackId, at: date, db) }
    }

    static func saveLyrics(_ lyrics: Lyrics?, trackId: String, at date: Date, _ db: Database) throws {
        let lines = lyrics.flatMap { try? JSONEncoder().encode($0.lines) }.flatMap { String(data: $0, encoding: .utf8) }
        let search = lyrics.map { SearchFold.fold($0.lines.map(\.text).joined(separator: "\n")) }
        try db.execute(sql: """
            INSERT OR REPLACE INTO lyric (trackId, lines, isSynced, searchText, fetchedAt) VALUES (?, ?, ?, ?, ?)
            """, arguments: [trackId, lines, lyrics?.isSynced ?? false, search, date])
    }

    /// Lyrics kept on the device: `.some(nil)` if the song is known to have none, `nil` if never fetched.
    public func storedLyrics(trackId: String) throws -> Lyrics?? {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT lines, isSynced FROM lyric WHERE trackId = ?", arguments: [trackId]) else {
                return nil
            }
            guard let json: String = row["lines"], let data = json.data(using: .utf8),
                  let lines = try? JSONDecoder().decode([Lyrics.Line].self, from: data) else { return .some(nil) }
            return .some(Lyrics(lines: lines, isSynced: row["isSynced"]))
        }
    }

    /// Songs whose lyrics are worth asking Jellyfin for: never asked (unless Jellyfin says there are none),
    /// or said to have lyrics but empty when last asked more than `recheckBefore`. Liked and most played first.
    public func tracksNeedingLyrics(limit: Int, recheckBefore: Date) throws -> [String] {
        try writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT track.id FROM track LEFT JOIN lyric ON lyric.trackId = track.id
                WHERE track.hasLyrics IS NOT 0
                  AND (lyric.trackId IS NULL OR (track.hasLyrics = 1 AND lyric.lines IS NULL AND lyric.fetchedAt < ?))
                ORDER BY track.isFavorite DESC, track.playCount DESC, track.id
                LIMIT ?
                """, arguments: [recheckBefore, limit])
        }
    }

    /// Forgets the lyrics kept for these songs (Jade-Server added or replaced them in Jellyfin), so they are
    /// asked again: the next indexing round fetches them, as if the song were new.
    public func forgetLyrics(trackIds: [String]) async throws {
        guard !trackIds.isEmpty else { return }
        try await writer.write { db in
            for chunk in stride(from: 0, to: trackIds.count, by: 500).map({ Array(trackIds[$0..<min($0 + 500, trackIds.count)]) }) {
                let marks = databaseQuestionMarks(count: chunk.count)
                try db.execute(sql: "DELETE FROM lyric WHERE trackId IN (\(marks))", arguments: StatementArguments(chunk))
                try db.execute(sql: "UPDATE track SET hasLyrics = NULL WHERE id IN (\(marks))", arguments: StatementArguments(chunk))
            }
        }
    }

    /// How many songs have lyrics on the device.
    public func lyricsCount() throws -> Int {
        try writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM lyric WHERE lines IS NOT NULL") ?? 0 }
    }

    /// Songs whose lyrics contain `text`, leaving out those whose title already matches it.
    func searchLyrics(_ text: String, limit: Int, _ db: Database) throws -> [LyricMatch] {
        let folded = SearchFold.fold(text)
        let rows = try Row.fetchAll(db, sql: """
            SELECT track.*, lyric.lines AS lyricLines FROM track JOIN lyric ON lyric.trackId = track.id
            WHERE lyric.searchText LIKE ? AND track.name NOT LIKE ? AND track.hasLyrics IS NOT 0
            ORDER BY track.isFavorite DESC, track.playCount DESC, track.name
            LIMIT ?
            """, arguments: [SearchFold.likePattern(text), "%" + text.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "") + "%", limit])
        return try rows.map { row in
            let track = try TrackRecord(row: row)
            let json: String? = row["lyricLines"]
            let lines = json.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode([Lyrics.Line].self, from: $0) } ?? []
            let line = lines.first { SearchFold.fold($0.text).contains(folded) }?.text ?? ""
            return LyricMatch(track: track, line: line.trimmingCharacters(in: .whitespaces))
        }
    }
}

/// Where lyrics come from. `JellyfinLyricsSource` in the app, a fake in tests.
public protocol LyricsSource: Sendable {
    func lyrics(trackId: String) async throws -> Lyrics?
}

public struct JellyfinLyricsSource: LyricsSource {
    let client: JellyfinClient
    public init(client: JellyfinClient) { self.client = client }
    public func lyrics(trackId: String) async throws -> Lyrics? { try await client.lyrics(itemId: trackId) }
}

/// Copies the lyrics of the library onto the device, a few songs at a time, so the search can look inside them
/// (also offline). It picks up where it stopped: songs already asked are not asked again.
public actor LyricsIndexer {
    /// Songs Jellyfin says have lyrics, but came back empty, are asked again after this long.
    public static let recheckInterval: TimeInterval = 7 * 24 * 3600

    let db: AppDatabase
    let source: LyricsSource
    let batchSize: Int
    let concurrency: Int
    let now: @Sendable () -> Date

    public init(db: AppDatabase, source: LyricsSource, batchSize: Int = 40, concurrency: Int = 4,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.db = db
        self.source = source
        self.batchSize = batchSize
        self.concurrency = concurrency
        self.now = now
    }

    /// Fetches until every song has been asked. Stops (throwing) when the server can't be reached
    /// or the task is cancelled; any other failure counts as "no lyrics" for that song.
    @discardableResult
    public func run() async throws -> Int {
        var fetched = 0
        while true {
            try Task.checkCancellation()
            let ids = try db.tracksNeedingLyrics(limit: batchSize, recheckBefore: now().addingTimeInterval(-Self.recheckInterval))
            if ids.isEmpty { return fetched }
            let results = try await fetch(ids)
            let date = now()
            try await db.writer.write { db in
                for (id, lyrics) in results { try AppDatabase.saveLyrics(lyrics, trackId: id, at: date, db) }
            }
            fetched += results.count
        }
    }

    private func fetch(_ ids: [String]) async throws -> [(String, Lyrics?)] {
        let source = self.source
        let width = max(1, concurrency)
        return try await withThrowingTaskGroup(of: (String, Lyrics?).self) { group in
            var results: [(String, Lyrics?)] = []
            var next = ids.makeIterator()
            func add() {
                guard let id = next.next() else { return }
                group.addTask {
                    do {
                        return (id, try await source.lyrics(trackId: id))
                    } catch let error as JellyfinError where Self.stops(error) {
                        throw error
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        return (id, nil)
                    }
                }
            }
            for _ in 0..<width { add() }
            while let result = try await group.next() {
                results.append(result)
                add()
            }
            return results
        }
    }

    /// Errors that mean "try again later", not "this song has no lyrics".
    static func stops(_ error: JellyfinError) -> Bool {
        switch error {
        case .serverUnreachable, .timedOut, .invalidCredentials: return true
        default: return false
        }
    }
}
