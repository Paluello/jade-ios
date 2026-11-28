import Foundation
import GRDB

public struct ArtistRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Hashable, Identifiable {
    public static let databaseTableName = "artist"
    public var id: String
    public var name: String
    public var sortName: String
    public var imageTag: String?
    public var nameKey: String?

    public init(id: String, name: String, sortName: String, imageTag: String? = nil) {
        self.id = id; self.name = name; self.sortName = sortName; self.imageTag = imageTag
        self.nameKey = ArtistNameKey.make(name)
    }
}

public struct AlbumRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Hashable, Identifiable {
    public static let databaseTableName = "album"
    public var id: String
    public var name: String
    public var sortName: String
    public var albumArtistId: String?
    public var albumArtistName: String?
    public var year: Int?
    public var imageTag: String?
    public var dateCreated: Date?

    public init(id: String, name: String, sortName: String, albumArtistId: String? = nil, albumArtistName: String? = nil,
                year: Int? = nil, imageTag: String? = nil, dateCreated: Date? = nil) {
        self.id = id; self.name = name; self.sortName = sortName; self.albumArtistId = albumArtistId
        self.albumArtistName = albumArtistName; self.year = year; self.imageTag = imageTag; self.dateCreated = dateCreated
    }
}

public struct TrackRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Hashable, Identifiable {
    public static let databaseTableName = "track"
    public var id: String
    public var name: String
    public var albumId: String?
    public var albumArtistName: String?
    public var artistNames: String?
    public var discNumber: Int?
    public var trackNumber: Int?
    public var durationSeconds: Double?
    public var container: String?
    public var dateCreated: Date?
    public var isFavorite: Bool = false
    /// Plays recorded by Jellyfin (all clients). Jade's own plays are in the `play` table too.
    public var playCount: Int = 0
    /// Whether Jellyfin says the song has lyrics. Nil when the server doesn't say (older than 10.9).
    public var hasLyrics: Bool?

    public init(id: String, name: String, albumId: String? = nil, albumArtistName: String? = nil, artistNames: String? = nil,
                discNumber: Int? = nil, trackNumber: Int? = nil, durationSeconds: Double? = nil, container: String? = nil,
                dateCreated: Date? = nil, isFavorite: Bool = false, playCount: Int = 0, hasLyrics: Bool? = nil) {
        self.hasLyrics = hasLyrics
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.id = id; self.name = name; self.albumId = albumId; self.albumArtistName = albumArtistName
        self.artistNames = artistNames; self.discNumber = discNumber; self.trackNumber = trackNumber
        self.durationSeconds = durationSeconds; self.container = container; self.dateCreated = dateCreated
    }
}

/// Single row (id = 1) describing the library sync.
public struct SyncStateRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Equatable {
    public static let databaseTableName = "syncState"
    public var id: Int = 1
    public var lastFullSync: Date?
    public var lastDeltaSync: Date?
    /// "full" or "delta" while a sync is running or was interrupted.
    public var inProgressKind: String?
    /// "MusicArtist" / "MusicAlbum" / "Audio": which item kind the interrupted sync was on.
    public var inProgressItemKind: String?
    public var inProgressStartIndex: Int?
    /// Moment the interrupted sync started; becomes the next delta's `since`.
    public var inProgressStartedAt: Date?

    public init() {}
}

public struct PlaylistRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Hashable, Identifiable {
    public static let databaseTableName = "playlist"
    public var id: String
    public var name: String
    public var sortName: String
    public var imageTag: String?
    public var trackCount: Int
    public var dateCreated: Date?

    public init(id: String, name: String, sortName: String, imageTag: String? = nil, trackCount: Int = 0, dateCreated: Date? = nil) {
        self.id = id; self.name = name; self.sortName = sortName; self.imageTag = imageTag
        self.trackCount = trackCount; self.dateCreated = dateCreated
    }
}

/// A song the person asked to keep on the device.
public struct DownloadRecord: Codable, FetchableRecord, PersistableRecord, Sendable, Hashable {
    public static let databaseTableName = "download"
    public enum State: String, Codable, Sendable, Hashable { case queued, done, failed }
    public var trackId: String
    public var state: State
    /// File name inside the downloads folder, once done.
    public var fileName: String?
    public var bytes: Int64?
    public var addedAt: Date
    public var error: String?

    public init(trackId: String, state: State = .queued, fileName: String? = nil, bytes: Int64? = nil, addedAt: Date = Date(), error: String? = nil) {
        self.trackId = trackId; self.state = state; self.fileName = fileName; self.bytes = bytes; self.addedAt = addedAt; self.error = error
    }
}
