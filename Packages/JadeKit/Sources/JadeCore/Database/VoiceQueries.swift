import Foundation
import GRDB

/// What a spoken request ("metti Rumours su Jade") found in the local library.
public enum VoiceMatch: Sendable, Equatable {
    case artist(ArtistRecord)
    case album(AlbumRecord)
    case playlist(PlaylistRecord)
    case track(TrackRecord)
}

/// Queries behind Siri and Comandi Rapidi. Everything reads the local library, so it works offline.
extension AppDatabase {
    public func artist(id: String) throws -> ArtistRecord? {
        try writer.read { try ArtistRecord.fetchOne($0, key: id) }
    }

    public func likedTracks() throws -> [TrackRecord] {
        try writer.read { try TrackRecord.filter(Column("isFavorite") == true).order(Column("name")).fetchAll($0) }
    }

    public func playlists() throws -> [PlaylistRecord] {
        try writer.read { try PlaylistRecord.order(Column("sortName")).fetchAll($0) }
    }

    /// Every song of the artist: albums from the oldest, then songs that belong to no album.
    public func tracks(ofArtist id: String) throws -> [TrackRecord] {
        let albums = try albums(ofArtist: id).sorted { ($0.year ?? .max, $0.sortName) < ($1.year ?? .max, $1.sortName) }
        var all: [TrackRecord] = []
        for album in albums { all += try tracks(ofAlbum: album.id) }
        return all + (try looseTracks(ofArtist: id))
    }

    /// The albums Siri should know by name first: the most played, then the newest.
    public func voiceAlbums(limit: Int) throws -> [AlbumRecord] {
        try writer.read { db in
            var albums = try AlbumRecord.fetchAll(db, sql: """
                SELECT album.* FROM album
                JOIN (SELECT track.albumId AS albumId, COUNT(*) AS plays
                      FROM play JOIN track ON track.id = play.trackId
                      WHERE track.albumId IS NOT NULL GROUP BY track.albumId) counted ON counted.albumId = album.id
                ORDER BY counted.plays DESC LIMIT ?
                """, arguments: [limit])
            if albums.count < limit {
                let seen = Set(albums.map(\.id))
                let newest = try AlbumRecord.order(Column("dateCreated").desc).limit(limit).fetchAll(db)
                albums += newest.filter { !seen.contains($0.id) }.prefix(limit - albums.count)
            }
            return albums
        }
    }

    /// The artists of those albums, once each.
    public func voiceArtists(limit: Int) throws -> [ArtistRecord] {
        let albums = try voiceAlbums(limit: limit * 2)
        return try writer.read { db in
            var seen = Set<String>()
            var artists: [ArtistRecord] = []
            for album in albums {
                guard let artist = try Self.artist(id: album.albumArtistId, name: album.albumArtistName, db) else { continue }
                if seen.insert(artist.nameKey ?? artist.id).inserted { artists.append(artist) }
                if artists.count == limit { break }
            }
            return artists
        }
    }

    /// The best match for free spoken text. An exact name wins (artist, album, playlist, song in this order);
    /// otherwise the first album, artist, playlist or song whose name contains the text.
    public func voiceMatch(_ text: String) throws -> VoiceMatch? {
        let found = try search(text, limit: 10)
        let wanted = Self.voiceKey(text)
        if let artist = found.artists.first(where: { Self.voiceKey($0.name) == wanted }) { return .artist(artist) }
        if let album = found.albums.first(where: { Self.voiceKey($0.name) == wanted }) { return .album(album) }
        if let playlist = found.playlists.first(where: { Self.voiceKey($0.name) == wanted }) { return .playlist(playlist) }
        if let track = found.tracks.first(where: { Self.voiceKey($0.name) == wanted }) { return .track(track) }
        if let album = found.albums.first { return .album(album) }
        if let artist = found.artists.first { return .artist(artist) }
        if let playlist = found.playlists.first { return .playlist(playlist) }
        if let track = found.tracks.first { return .track(track) }
        return nil
    }

    /// Siri writes "the smiths" for "The Smiths" and drops accents and punctuation now and then.
    static func voiceKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }
}
