import Foundation
import GRDB

extension AppDatabase {
    public func observePlaylists() -> AsyncThrowingStream<[PlaylistRecord], Error> {
        observe { try PlaylistRecord.order(Column("sortName")).fetchAll($0) }
    }

    public func playlist(id: String) throws -> PlaylistRecord? {
        try writer.read { try PlaylistRecord.fetchOne($0, key: id) }
    }

    static func playlistTracksSQL() -> String {
        """
        SELECT track.* FROM playlistItem JOIN track ON track.id = playlistItem.trackId
        WHERE playlistItem.playlistId = ? ORDER BY playlistItem.position
        """
    }

    /// Songs of a playlist, in playlist order (a song can appear more than once).
    public func tracks(ofPlaylist id: String) throws -> [TrackRecord] {
        try writer.read { try TrackRecord.fetchAll($0, sql: Self.playlistTracksSQL(), arguments: [id]) }
    }

    public func observeTracks(ofPlaylist id: String) -> AsyncThrowingStream<[TrackRecord], Error> {
        observe { try TrackRecord.fetchAll($0, sql: Self.playlistTracksSQL(), arguments: [id]) }
    }
}
