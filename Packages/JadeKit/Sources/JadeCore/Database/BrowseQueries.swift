import Foundation
import GRDB

public struct SearchResults: Sendable, Equatable {
    public var artists: [ArtistRecord] = []
    public var albums: [AlbumRecord] = []
    public var tracks: [TrackRecord] = []
    public var isEmpty: Bool { artists.isEmpty && albums.isEmpty && tracks.isEmpty }
    public init() {}
}

/// Queries behind Home, Search and Library.
extension AppDatabase {
    /// One row per artist name: Jellyfin duplicates ("Ivan Della Mea" / "Ivan della Mea") show once.
    static let distinctArtistsSQL = """
        SELECT * FROM artist WHERE rowid IN (SELECT MIN(rowid) FROM artist GROUP BY COALESCE(nameKey, id))
        """

    public func observeArtists() -> AsyncThrowingStream<[ArtistRecord], Error> {
        observe { try ArtistRecord.fetchAll($0, sql: Self.distinctArtistsSQL + " ORDER BY sortName") }
    }

    public func artistCount() throws -> Int {
        try writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(DISTINCT COALESCE(nameKey, id)) FROM artist") ?? 0 }
    }

    public func albumCount() throws -> Int {
        try writer.read { try AlbumRecord.fetchCount($0) }
    }

    /// Tracks credited to this artist that belong to no known album (singles, loose files).
    public func looseTracks(ofArtist artistId: String) throws -> [TrackRecord] {
        try writer.read { db in
            guard let key = try String.fetchOne(db, sql: "SELECT nameKey FROM artist WHERE id = ?", arguments: [artistId]) else { return [] }
            let loose = try TrackRecord.fetchAll(db, sql: "SELECT * FROM track WHERE albumId IS NULL OR albumId NOT IN (SELECT id FROM album) ORDER BY name")
            return loose.filter { track in
                let names = [track.albumArtistName].compactMap { $0 } + (track.artistNames?.components(separatedBy: ", ") ?? [])
                return names.contains { ArtistNameKey.make($0) == key }
            }
        }
    }

    public func observeLikedTracks() -> AsyncThrowingStream<[TrackRecord], Error> {
        observe { try TrackRecord.filter(Column("isFavorite") == true).order(Column("name")).fetchAll($0) }
    }

    public func likedCount() throws -> Int {
        try writer.read { try TrackRecord.filter(Column("isFavorite") == true).fetchCount($0) }
    }

    public func setFavorite(trackId: String, _ value: Bool) async throws {
        try await writer.write { try $0.execute(sql: "UPDATE track SET isFavorite = ? WHERE id = ?", arguments: [value, trackId]) }
    }

    public func track(id: String) throws -> TrackRecord? {
        try writer.read { try TrackRecord.fetchOne($0, key: id) }
    }

    public func album(id: String) throws -> AlbumRecord? {
        try writer.read { try AlbumRecord.fetchOne($0, key: id) }
    }

    /// Search by name in the local library, grouped by kind. Works offline.
    public func search(_ text: String, limit: Int = 20) throws -> SearchResults {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return SearchResults() }
        let pattern = "%" + term.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "") + "%"
        return try writer.read { db in
            var results = SearchResults()
            results.artists = try ArtistRecord.fetchAll(db, sql: Self.distinctArtistsSQL + " AND name LIKE ? ORDER BY sortName LIMIT ?", arguments: [pattern, limit])
            results.albums = try AlbumRecord.fetchAll(db, sql: "SELECT * FROM album WHERE name LIKE ? ORDER BY sortName LIMIT ?", arguments: [pattern, limit])
            results.tracks = try TrackRecord.fetchAll(db, sql: "SELECT * FROM track WHERE name LIKE ? ORDER BY name LIMIT ?", arguments: [pattern, limit])
            return results
        }
    }

    public func observeRecentlyAddedAlbums(limit: Int) -> AsyncThrowingStream<[AlbumRecord], Error> {
        observe { try AlbumRecord.order(Column("dateCreated").desc).limit(limit).fetchAll($0) }
    }

    public func observeRecentlyPlayedAlbums(limit: Int) -> AsyncThrowingStream<[AlbumRecord], Error> {
        observe { db in
            try AlbumRecord.fetchAll(db, sql: """
                SELECT album.* FROM album
                JOIN (SELECT track.albumId AS albumId, MAX(play.playedAt) AS lastPlayed
                      FROM play JOIN track ON track.id = play.trackId
                      WHERE track.albumId IS NOT NULL GROUP BY track.albumId) recent ON recent.albumId = album.id
                ORDER BY recent.lastPlayed DESC LIMIT ?
                """, arguments: [limit])
        }
    }

    public func recordPlay(trackId: String, at date: Date = Date()) async throws {
        try await writer.write { try $0.execute(sql: "INSERT INTO play (trackId, playedAt) VALUES (?, ?)", arguments: [trackId, date]) }
    }

    public func randomTracks(limit: Int) throws -> [TrackRecord] {
        try writer.read { try TrackRecord.fetchAll($0, sql: "SELECT * FROM track ORDER BY RANDOM() LIMIT ?", arguments: [limit]) }
    }
}
