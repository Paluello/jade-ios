import Foundation
import GRDB
import JellyfinKit

/// Where playlists come from. `JellyfinPlaylistSource` in the app, a fake in tests.
public protocol PlaylistSource: Sendable {
    func playlists() async throws -> [BaseItemDTO]
    func playlistItems(playlistId: String, startIndex: Int, limit: Int) async throws -> ItemsPage
}

public struct JellyfinPlaylistSource: PlaylistSource {
    let client: JellyfinClient
    let userId: String

    public init(client: JellyfinClient, session: JellyfinSession) {
        self.client = client
        self.userId = session.userId
    }

    public func playlists() async throws -> [BaseItemDTO] {
        try await client.playlists(userId: userId).items
    }

    public func playlistItems(playlistId: String, startIndex: Int, limit: Int) async throws -> ItemsPage {
        try await client.playlistItems(userId: userId, playlistId: playlistId, startIndex: startIndex, limit: limit)
    }
}

/// Mirrors the user's playlists. Playlists are few and change often, so every run reads them whole
/// and replaces the local copy in one transaction: a failure leaves the previous copy untouched.
public struct PlaylistSync: Sendable {
    let db: AppDatabase
    let source: PlaylistSource
    let pageSize: Int

    public init(db: AppDatabase, source: PlaylistSource, pageSize: Int = 500) {
        self.db = db
        self.source = source
        self.pageSize = pageSize
    }

    public func run() async throws {
        let lists = try await source.playlists()
        var contents: [(BaseItemDTO, [BaseItemDTO])] = []
        for list in lists {
            var items: [BaseItemDTO] = []
            var start = 0
            while true {
                let page = try await source.playlistItems(playlistId: list.id, startIndex: start, limit: pageSize)
                items += page.items
                start += pageSize
                if page.items.isEmpty || start >= page.totalRecordCount { break }
            }
            contents.append((list, items.filter { $0.type == nil || $0.type == "Audio" }))
        }
        let snapshot = contents
        try await db.writer.write { db in
            try db.execute(sql: "DELETE FROM playlistItem")
            try db.execute(sql: "DELETE FROM playlist")
            for (list, items) in snapshot {
                try PlaylistRecord(id: list.id, name: list.name ?? "", sortName: (list.sortName ?? list.name ?? list.id).lowercased(),
                                   imageTag: list.imageTags?["Primary"], trackCount: items.count, dateCreated: list.dateCreated).insert(db)
                for (position, item) in items.enumerated() {
                    if try !TrackRecord.exists(db, key: item.id) { try TrackRecord(item).insert(db) }
                    try db.execute(sql: "INSERT INTO playlistItem (playlistId, position, trackId) VALUES (?, ?, ?)",
                                   arguments: [list.id, position, item.id])
                }
            }
        }
    }
}
