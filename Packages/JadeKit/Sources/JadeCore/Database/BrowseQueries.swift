import Foundation
import GRDB

public struct SearchResults: Sendable, Equatable {
    public var artists: [ArtistRecord] = []
    public var albums: [AlbumRecord] = []
    public var tracks: [TrackRecord] = []
    public var playlists: [PlaylistRecord] = []
    /// Songs found inside their lyrics (title not matching), shown with a "Nel testo" tag.
    public var lyricMatches: [LyricMatch] = []
    public var isEmpty: Bool { artists.isEmpty && albums.isEmpty && tracks.isEmpty && playlists.isEmpty && lyricMatches.isEmpty }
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

    public func trackCount() throws -> Int {
        try writer.read { try TrackRecord.fetchCount($0) }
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

    /// The artist page for an album: its album artist by id, else the artist with the same name.
    public func artist(forAlbum albumId: String) throws -> ArtistRecord? {
        try writer.read { db in
            guard let album = try AlbumRecord.fetchOne(db, key: albumId) else { return nil }
            return try Self.artist(id: album.albumArtistId, name: album.albumArtistName, db)
        }
    }

    /// The artist page for a song: its album's artist, else its first credited artist.
    public func artist(forTrack trackId: String) throws -> ArtistRecord? {
        try writer.read { db in
            guard let track = try TrackRecord.fetchOne(db, key: trackId) else { return nil }
            if let albumId = track.albumId, let album = try AlbumRecord.fetchOne(db, key: albumId),
               let artist = try Self.artist(id: album.albumArtistId, name: album.albumArtistName, db) {
                return artist
            }
            let names = [track.albumArtistName].compactMap { $0 } + (track.artistNames?.components(separatedBy: ", ") ?? [])
            for name in names {
                if let artist = try Self.artist(id: nil, name: name, db) { return artist }
            }
            return nil
        }
    }

    /// The artist's songs you listen to most: Jellyfin's play count plus plays in Jade not yet sent to Jellyfin,
    /// then liked songs.
    public func topTracks(ofArtist artistId: String, limit: Int) throws -> [TrackRecord] {
        let albumIds = try albums(ofArtist: artistId).map(\.id)
        let loose = try looseTracks(ofArtist: artistId).map(\.id)
        return try writer.read { db in
            let ids = albumIds + loose
            guard !ids.isEmpty else { return [] }
            let marks = Array(repeating: "?", count: albumIds.count).joined(separator: ",")
            let looseMarks = Array(repeating: "?", count: loose.count).joined(separator: ",")
            var conditions: [String] = []
            if !albumIds.isEmpty { conditions.append("track.albumId IN (\(marks))") }
            if !loose.isEmpty { conditions.append("track.id IN (\(looseMarks))") }
            return try TrackRecord.fetchAll(db, sql: """
                SELECT track.* FROM track
                LEFT JOIN (SELECT trackId, COUNT(*) AS n FROM play WHERE counted AND NOT sentToJellyfin GROUP BY trackId) local ON local.trackId = track.id
                WHERE \(conditions.joined(separator: " OR "))
                ORDER BY track.playCount + COALESCE(local.n, 0) DESC, track.isFavorite DESC, track.name
                LIMIT ?
                """, arguments: StatementArguments(ids + [String(limit)]))
        }
    }

    static func artist(id: String?, name: String?, _ db: Database) throws -> ArtistRecord? {
        if let id, let artist = try ArtistRecord.fetchOne(db, key: id) { return artist }
        guard let name else { return nil }
        let key = ArtistNameKey.make(name)
        return try ArtistRecord.fetchOne(db, sql: "SELECT * FROM artist WHERE nameKey = ? ORDER BY rowid LIMIT 1", arguments: [key])
    }

    /// Search by name in the local library, grouped by kind, plus songs whose lyrics contain the text. Works offline.
    public func search(_ text: String, limit: Int = 20) throws -> SearchResults {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return SearchResults() }
        let pattern = "%" + term.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "") + "%"
        return try writer.read { db in
            var results = SearchResults()
            results.artists = try ArtistRecord.fetchAll(db, sql: Self.distinctArtistsSQL + " AND name LIKE ? ORDER BY sortName LIMIT ?", arguments: [pattern, limit])
            results.albums = try AlbumRecord.fetchAll(db, sql: "SELECT * FROM album WHERE name LIKE ? ORDER BY sortName LIMIT ?", arguments: [pattern, limit])
            results.tracks = try TrackRecord.fetchAll(db, sql: "SELECT * FROM track WHERE name LIKE ? ORDER BY name LIMIT ?", arguments: [pattern, limit])
            results.playlists = try PlaylistRecord.fetchAll(db, sql: "SELECT * FROM playlist WHERE name LIKE ? ORDER BY sortName LIMIT ?", arguments: [pattern, limit])
            // One or two letters would match almost every song's lyrics.
            if term.count >= 3 { results.lyricMatches = try searchLyrics(term, limit: limit, db) }
            return results
        }
    }

    /// "Ascolta insieme": what a guest finds in the host's library. Matches titles and artists, so
    /// typing a band's name shows its albums and songs. With no text, the albums added most recently.
    public func roomSearch(_ text: String, limit: Int = 30) throws -> (tracks: [TrackRecord], albums: [AlbumRecord]) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return try writer.read { db in
            guard !term.isEmpty else {
                let albums = try AlbumRecord.fetchAll(db, sql: "SELECT * FROM album ORDER BY dateCreated DESC LIMIT ?", arguments: [limit])
                return ([], albums)
            }
            let pattern = "%" + term.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "") + "%"
            let albums = try AlbumRecord.fetchAll(db, sql: """
                SELECT * FROM album WHERE name LIKE ? OR albumArtistName LIKE ?
                ORDER BY (name LIKE ?) DESC, albumArtistName, year DESC, sortName LIMIT ?
                """, arguments: [pattern, pattern, pattern, limit])
            let tracks = try TrackRecord.fetchAll(db, sql: """
                SELECT * FROM track WHERE name LIKE ? OR artistNames LIKE ? OR albumArtistName LIKE ?
                ORDER BY (name LIKE ?) DESC, playCount DESC, name LIMIT ?
                """, arguments: [pattern, pattern, pattern, pattern, limit])
            return (tracks, albums)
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
                      WHERE play.counted AND track.albumId IS NOT NULL GROUP BY track.albumId) recent ON recent.albumId = album.id
                ORDER BY recent.lastPlayed DESC LIMIT ?
                """, arguments: [limit])
        }
    }


    public func randomTracks(limit: Int) throws -> [TrackRecord] {
        try writer.read { try TrackRecord.fetchAll($0, sql: "SELECT * FROM track ORDER BY RANDOM() LIMIT ?", arguments: [limit]) }
    }
}
