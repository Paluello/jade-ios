import Foundation
import GRDB
import JellyfinKit

/// Where library pages come from. `JellyfinLibrarySource` in the app, a fake in tests.
public protocol LibrarySource: Sendable {
    func page(kind: ItemKind, startIndex: Int, limit: Int, since: Date?) async throws -> ItemsPage
}

public struct JellyfinLibrarySource: LibrarySource {
    let client: JellyfinClient
    let userId: String

    public init(client: JellyfinClient, session: JellyfinSession) {
        self.client = client
        self.userId = session.userId
    }

    public func page(kind: ItemKind, startIndex: Int, limit: Int, since: Date?) async throws -> ItemsPage {
        try await client.items(userId: userId, kind: kind, startIndex: startIndex, limit: limit, minDateLastSaved: since)
    }
}

public enum SyncKind: String, Sendable {
    case full, delta
}

public struct SyncProgress: Sendable, Equatable {
    public let kind: ItemKind
    public let done: Int
    public let total: Int
}

/// Copies the Jellyfin library into `AppDatabase`, one page per transaction.
///
/// - `full` walks artists, albums and tracks, then deletes local rows Jellyfin no longer has.
/// - `delta` asks only for items saved since the last sync, minus `deltaOverlap` (no deletions).
/// - An interrupted run of the same kind resumes from the page where it stopped.
public actor LibrarySync {
    public static let fullSyncInterval: TimeInterval = 7 * 24 * 3600
    public static let deltaOverlap: TimeInterval = 6 * 3600

    let db: AppDatabase
    let source: LibrarySource
    let pageSize: Int
    let now: @Sendable () -> Date
    let onProgress: @Sendable (SyncProgress) -> Void

    public init(db: AppDatabase, source: LibrarySource, pageSize: Int = 500,
                now: @escaping @Sendable () -> Date = Date.init,
                onProgress: @escaping @Sendable (SyncProgress) -> Void = { _ in }) {
        self.db = db
        self.source = source
        self.pageSize = pageSize
        self.now = now
        self.onProgress = onProgress
    }

    public func recommendedKind() throws -> SyncKind {
        let state = try db.syncState()
        guard let lastFull = state.lastFullSync else { return .full }
        return now().timeIntervalSince(lastFull) > Self.fullSyncInterval ? .full : .delta
    }

    /// Like `recommendedKind`, but a delta becomes a full sync when Jellyfin has a different number of
    /// albums or songs than the device: a delta trusts Jellyfin's "last saved" dates, and some servers miss
    /// new items. Songs too, because an album saved while Jellyfin was still scanning its folder arrives
    /// without its songs (and with the folder's name), and the album count alone then looks right.
    public func checkedKind() async throws -> SyncKind {
        let kind = try recommendedKind()
        guard kind == .delta else { return kind }
        let albums = try await source.page(kind: .album, startIndex: 0, limit: 1, since: nil).totalRecordCount
        guard albums == (try db.albumCount()) else { return .full }
        let tracks = try await source.page(kind: .track, startIndex: 0, limit: 1, since: nil).totalRecordCount
        return tracks == (try db.trackCount()) ? .delta : .full
    }

    public func run(_ requested: SyncKind) async throws {
        var state = try db.syncState()
        let kind: SyncKind = (requested == .delta && state.lastFullSync == nil) ? .full : requested
        let resuming = state.inProgressKind == kind.rawValue && state.inProgressStartedAt != nil
        let startedAt = resuming ? state.inProgressStartedAt! : now()
        // Overlap: Jellyfin can save an item a little before it shows up in queries (during a scan),
        // and the phone's clock can differ from the server's. Upserts make re-reading cheap.
        let since: Date? = kind == .delta
            ? (state.lastDeltaSync ?? state.lastFullSync).map { $0.addingTimeInterval(-Self.deltaOverlap) } : nil

        if !resuming {
            state.inProgressKind = kind.rawValue
            state.inProgressItemKind = ItemKind.artist.rawValue
            state.inProgressStartIndex = 0
            state.inProgressStartedAt = startedAt
            let fresh = state
            try await db.writer.write { db in
                if kind == .full {
                    try db.execute(sql: "DELETE FROM syncSeen")
                    try db.execute(sql: "DELETE FROM syncTotal")
                }
                try fresh.save(db)
            }
        }

        let order: [ItemKind] = [.artist, .album, .track]
        let resumeKind = state.inProgressItemKind.flatMap(ItemKind.init(rawValue:)) ?? .artist
        let firstIndex = order.firstIndex(of: resumeKind) ?? 0

        for (position, itemKind) in order.enumerated() where position >= firstIndex {
            var startIndex = position == firstIndex ? (state.inProgressStartIndex ?? 0) : 0
            while true {
                let page = try await source.page(kind: itemKind, startIndex: startIndex, limit: pageSize, since: since)
                let next = startIndex + pageSize
                let progressState = state
                try await db.writer.write { db in
                    for dto in page.items {
                        switch itemKind {
                        case .artist: try ArtistRecord(dto).upsert(db)
                        case .album:
                            try AlbumRecord(dto).upsert(db)
                            try db.execute(sql: "DELETE FROM albumArtist WHERE albumId = ?", arguments: [dto.id])
                            for artist in dto.albumArtists ?? [] {
                                try db.execute(sql: "INSERT OR IGNORE INTO albumArtist (albumId, artistId, artistNameKey) VALUES (?, ?, ?)",
                                               arguments: [dto.id, artist.id, artist.name.map(ArtistNameKey.make)])
                            }
                        case .track: try TrackRecord(dto).upsert(db)
                        }
                        if kind == .full {
                            try db.execute(sql: "INSERT OR IGNORE INTO syncSeen (id, kind) VALUES (?, ?)",
                                           arguments: [dto.id, itemKind.rawValue])
                        }
                    }
                    if kind == .full {
                        try db.execute(sql: "INSERT OR REPLACE INTO syncTotal (kind, total) VALUES (?, ?)",
                                       arguments: [itemKind.rawValue, page.totalRecordCount])
                    }
                    var updated = progressState
                    updated.inProgressItemKind = itemKind.rawValue
                    updated.inProgressStartIndex = next
                    try updated.save(db)
                }
                state.inProgressItemKind = itemKind.rawValue
                state.inProgressStartIndex = next
                onProgress(SyncProgress(kind: itemKind, done: min(next, page.totalRecordCount), total: page.totalRecordCount))
                if next >= page.totalRecordCount { break }
                startIndex = next
            }
        }

        let finalState = state
        try await db.writer.write { db in
            if kind == .full {
                let tables: [(ItemKind, String)] = [(.artist, "artist"), (.album, "album"), (.track, "track")]
                for (itemKind, table) in tables {
                    let seen = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM syncSeen WHERE kind = ?", arguments: [itemKind.rawValue]) ?? 0
                    let total = try Int.fetchOne(db, sql: "SELECT total FROM syncTotal WHERE kind = ?", arguments: [itemKind.rawValue]) ?? 0
                    // Fewer items than Jellyfin claims: the walk missed some, so deleting would lose real music.
                    guard seen >= total else { continue }
                    try db.execute(sql: "DELETE FROM \(table) WHERE id NOT IN (SELECT id FROM syncSeen WHERE kind = ?)",
                                   arguments: [itemKind.rawValue])
                }
                try db.execute(sql: "DELETE FROM albumArtist WHERE albumId NOT IN (SELECT id FROM album)")
                try db.execute(sql: "DELETE FROM syncSeen")
                try db.execute(sql: "DELETE FROM syncTotal")
            }
            var done = finalState
            if kind == .full { done.lastFullSync = startedAt }
            done.lastDeltaSync = startedAt
            done.inProgressKind = nil
            done.inProgressItemKind = nil
            done.inProgressStartIndex = nil
            done.inProgressStartedAt = nil
            try done.save(db)
        }
    }
}
