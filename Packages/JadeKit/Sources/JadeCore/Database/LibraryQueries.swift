import Foundation
import GRDB

/// Live queries for the UI: each stream yields the current value, then a new one after every change.
/// The app never imports GRDB; it only iterates these streams.
extension AppDatabase {
    public func observe<T: Sendable>(_ fetch: @escaping @Sendable (Database) throws -> T) -> AsyncThrowingStream<T, Error> {
        let observation = ValueObservation.tracking(fetch)
        let writer = self.writer
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await value in observation.values(in: writer) {
                        continuation.yield(value)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func observeArtists() -> AsyncThrowingStream<[ArtistRecord], Error> {
        observe { try ArtistRecord.order(Column("sortName")).fetchAll($0) }
    }

    public func observeAlbums() -> AsyncThrowingStream<[AlbumRecord], Error> {
        observe { try AlbumRecord.order(Column("sortName")).fetchAll($0) }
    }

    public func observeAlbums(ofArtist id: String) -> AsyncThrowingStream<[AlbumRecord], Error> {
        observe { try AlbumRecord.filter(Column("albumArtistId") == id).order(Column("year").ascNullsLast, Column("sortName")).fetchAll($0) }
    }

    public func observeTracks(ofAlbum id: String) -> AsyncThrowingStream<[TrackRecord], Error> {
        observe { db in
            try TrackRecord.filter(Column("albumId") == id)
                .order(Column("discNumber").ascNullsLast, Column("trackNumber").ascNullsLast, Column("name"))
                .fetchAll(db)
        }
    }

    /// Removes the local library (used on sign-out).
    public func eraseLibrary() async throws {
        try await writer.write { db in try Self.erase(db) }
    }

    /// Ties the local library to one account (`serverId/userId`). If another account filled it,
    /// everything is erased first, so a person never sees someone else's library.
    public func claim(owner: String) async throws {
        try await writer.write { db in
            let current = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'owner'")
            if current != owner {
                try Self.erase(db)
                try db.execute(sql: "INSERT OR REPLACE INTO meta (key, value) VALUES ('owner', ?)", arguments: [owner])
            }
        }
    }

    static func erase(_ db: Database) throws {
        for table in ["artist", "album", "track", "syncState", "syncSeen", "syncTotal"] {
            try db.execute(sql: "DELETE FROM \(table)")
        }
        try db.execute(sql: "DELETE FROM meta WHERE key = 'owner'")
    }
}
