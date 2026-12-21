import Foundation
import GRDB

/// The local copy of the Jellyfin library. The UI reads only from here.
public final class AppDatabase: Sendable {
    public let writer: any DatabaseWriter

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// WAL database at `url`, creating the parent folder. The app passes a path in Application Support.
    public static func onDisk(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try AppDatabase(DatabasePool(path: url.path))
    }

    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "artist") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("sortName", .text).notNull().indexed()
                t.column("imageTag", .text)
            }
            // No foreign keys: delta pages can mention items not synced yet. Full sync prunes orphans.
            try db.create(table: "album") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("sortName", .text).notNull().indexed()
                t.column("albumArtistId", .text).indexed()
                t.column("albumArtistName", .text)
                t.column("year", .integer)
                t.column("imageTag", .text)
                t.column("dateCreated", .datetime)
            }
            try db.create(table: "track") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("albumId", .text).indexed()
                t.column("albumArtistName", .text)
                t.column("artistNames", .text)
                t.column("discNumber", .integer)
                t.column("trackNumber", .integer)
                t.column("durationSeconds", .double)
                t.column("container", .text)
                t.column("dateCreated", .datetime)
            }
            try db.create(table: "syncState") { t in
                t.primaryKey("id", .integer).check { $0 == 1 }
                t.column("lastFullSync", .datetime)
                t.column("lastDeltaSync", .datetime)
                t.column("inProgressKind", .text)
                t.column("inProgressItemKind", .text)
                t.column("inProgressStartIndex", .integer)
                t.column("inProgressStartedAt", .datetime)
            }
            // IDs seen by the running full sync; survives restarts so a resumed sync can still prune.
            try db.create(table: "syncSeen") { t in
                t.primaryKey("id", .text)
                t.column("kind", .text).notNull().indexed()
            }
            // Jellyfin's last reported total per kind in the running full sync. Pruning a kind happens
            // only if every item was actually seen, so a page that silently drops items deletes nothing.
            try db.create(table: "syncTotal") { t in
                t.primaryKey("kind", .text)
                t.column("total", .integer).notNull()
            }
            // Small key/value store; `owner` is the account the library belongs to.
            try db.create(table: "meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text)
            }
        }
        // Albums can have several album artists ("A & B"): link the album to each of them.
        // Existing libraries lack the links, so the next sync is a full one.
        migrator.registerMigration("v2-album-artists") { db in
            try db.create(table: "albumArtist") { t in
                t.column("albumId", .text).notNull()
                t.column("artistId", .text).notNull().indexed()
                t.primaryKey(["albumId", "artistId"])
            }
            try db.execute(sql: "UPDATE syncState SET lastFullSync = NULL")
        }
        // Jellyfin can keep two artist entities with the same name; match by name when the id is unknown.
        migrator.registerMigration("v3-artist-name-keys") { db in
            try db.alter(table: "artist") { t in t.add(column: "nameKey", .text).indexed() }
            try db.alter(table: "albumArtist") { t in t.add(column: "artistNameKey", .text).indexed() }
            try db.execute(sql: "UPDATE syncState SET lastFullSync = NULL")
        }
        // Liked songs come from Jellyfin favourites; plays are recorded locally for Home (and later recommendations).
        migrator.registerMigration("v4-favorites-plays") { db in
            try db.alter(table: "track") { t in t.add(column: "isFavorite", .boolean).notNull().defaults(to: false) }
            try db.create(table: "play") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("trackId", .text).notNull().indexed()
                t.column("playedAt", .datetime).notNull().indexed()
            }
            try db.execute(sql: "UPDATE syncState SET lastFullSync = NULL")
        }
        // Jellyfin playlists (mirrored whole on each sync) and songs kept on the device.
        migrator.registerMigration("v5-playlists-downloads") { db in
            try db.create(table: "playlist") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("sortName", .text).notNull().indexed()
                t.column("imageTag", .text)
                t.column("trackCount", .integer).notNull().defaults(to: 0)
                t.column("dateCreated", .datetime)
            }
            try db.create(table: "playlistItem") { t in
                t.column("playlistId", .text).notNull()
                t.column("position", .integer).notNull()
                t.column("trackId", .text).notNull().indexed()
                t.primaryKey(["playlistId", "position"])
            }
            try db.create(table: "download") { t in
                t.primaryKey("trackId", .text)
                t.column("state", .text).notNull().indexed()
                t.column("fileName", .text)
                t.column("bytes", .integer)
                t.column("addedAt", .datetime).notNull()
                t.column("error", .text)
            }
        }
        // Play counts from Jellyfin, for an artist's most played songs. Full sync to fill them.
        migrator.registerMigration("v6-play-counts") { db in
            try db.alter(table: "track") { t in t.add(column: "playCount", .integer).notNull().defaults(to: 0) }
            try db.execute(sql: "UPDATE syncState SET lastFullSync = NULL")
        }
        // Lyrics kept on the device: the search looks inside them, and the player shows them offline.
        // `lines` is nil when the song has none. Full sync to learn which songs have lyrics.
        migrator.registerMigration("v7-lyrics") { db in
            try db.alter(table: "track") { t in t.add(column: "hasLyrics", .boolean) }
            try db.create(table: "lyric") { t in
                t.primaryKey("trackId", .text)
                t.column("lines", .text)
                t.column("isSynced", .boolean).notNull().defaults(to: false)
                t.column("searchText", .text)
                t.column("fetchedAt", .datetime).notNull()
            }
            try db.execute(sql: "UPDATE syncState SET lastFullSync = NULL")
        }
        // Each play keeps how long it lasted, whether it was skipped, and whether it already reached Jellyfin
        // and Jade-Server. A row is written when the song starts (`endedAt` nil) and closed when it stops.
        migrator.registerMigration("v8-play-details") { db in
            try db.alter(table: "play") { t in
                t.add(column: "secondsPlayed", .double).notNull().defaults(to: 0)
                t.add(column: "durationSeconds", .double)
                t.add(column: "endedAt", .datetime)
                t.add(column: "skipped", .boolean).notNull().defaults(to: false)
                t.add(column: "counted", .boolean).notNull().defaults(to: false)
                t.add(column: "sentToJellyfin", .boolean).notNull().defaults(to: false)
                t.add(column: "sentToServer", .boolean).notNull().defaults(to: false)
            }
            // Older rows only say that a song started. They still count, and go to Jellyfin like new ones;
            // Jade-Server gets only plays with a real length.
            try db.execute(sql: "UPDATE play SET endedAt = playedAt, counted = 1, sentToServer = 1")
        }
        // Where a play started from ("mix:<id>"…), so Jade-Server learns what gets skipped inside its mixes.
        migrator.registerMigration("v9-play-context") { db in
            try db.alter(table: "play") { t in t.add(column: "context", .text) }
        }
        return migrator
    }

    /// Albums where `artistId` is one of the album artists, not only the first.
    static func albumsRequest(ofArtist artistId: String) -> QueryInterfaceRequest<AlbumRecord> {
        // Every artist row sharing the name key counts as the same artist (Jellyfin duplicates).
        AlbumRecord.filter(sql: """
            albumArtistId IN (SELECT id FROM artist WHERE nameKey = (SELECT nameKey FROM artist WHERE id = :id)) OR id IN (
                SELECT albumId FROM albumArtist
                WHERE artistId IN (SELECT id FROM artist WHERE nameKey = (SELECT nameKey FROM artist WHERE id = :id))
                   OR artistId = :id
                   OR (artistNameKey = (SELECT nameKey FROM artist WHERE id = :id)
                       AND artistId NOT IN (SELECT id FROM artist)))
            """, arguments: ["id": artistId])
    }

    public func albums(ofArtist id: String) throws -> [AlbumRecord] {
        try writer.read { db in
            try Self.albumsRequest(ofArtist: id).order(Column("sortName")).fetchAll(db)
        }
    }

    public func tracks(ofAlbum id: String) throws -> [TrackRecord] {
        try writer.read { db in
            try TrackRecord.filter(Column("albumId") == id)
                .order(Column("discNumber").ascNullsLast, Column("trackNumber").ascNullsLast, Column("name"))
                .fetchAll(db)
        }
    }

    public func syncState() throws -> SyncStateRecord {
        try writer.read { db in try SyncStateRecord.fetchOne(db, key: 1) } ?? SyncStateRecord()
    }
}
