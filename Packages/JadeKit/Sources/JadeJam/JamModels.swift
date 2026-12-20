import Foundation

/// "Ascolta insieme": one phone (the host) plays its music and sends it, through iroh, to up to five
/// friends' phones, wherever they are. Everyone sees the same queue and can add, remove and move songs.
/// This module holds what both sides agree on (messages, queue rules, timing); the network and the
/// audio live in the app.
public enum Jam {
    /// The iroh protocol name. Bump the number when the messages change in a way old apps can't read.
    public static let alpn = Data("jade/jam/1".utf8)
    public static let protocolVersion = 1
    /// Guests in a room besides the host.
    public static let maxGuests = 5
}

/// A song as guests see it: what to show and how long it lasts. The audio comes from the host.
public struct JamTrack: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var artist: String?
    public var album: String?
    public var albumId: String?
    public var durationSeconds: Double?
    /// File type on the host ("flac", "mp3", "m4a"...), so the guest's player knows how to read it.
    public var container: String?

    public init(id: String, name: String, artist: String? = nil, album: String? = nil, albumId: String? = nil,
                durationSeconds: Double? = nil, container: String? = nil) {
        self.id = id; self.name = name; self.artist = artist; self.album = album; self.albumId = albumId
        self.durationSeconds = durationSeconds; self.container = container
    }
}

/// An album in the host's library, found by a guest's search.
public struct JamAlbum: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var artist: String?
    public var year: Int?

    public init(id: String, name: String, artist: String? = nil, year: Int? = nil) {
        self.id = id; self.name = name; self.artist = artist; self.year = year
    }
}

public struct JamGuest: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Everything a guest needs to show the room and play in step with the host.
public struct JamRoomState: Codable, Sendable, Equatable {
    public var hostName: String
    public var queue: [JamTrack]
    /// Position of the song playing in `queue`; nil when nothing plays.
    public var currentIndex: Int?
    public var isPlaying: Bool
    /// Where the song was, in seconds, at `hostTimeMs` (the host's clock). While playing, the position
    /// moves on from there at normal speed.
    public var positionSeconds: Double
    public var hostTimeMs: Int64
    /// Who added each song (by track position in `queue`), when a guest did.
    public var addedBy: [String?]
    public var guests: [JamGuest]
    /// Goes up at every change, so a guest can drop an older state that arrives late.
    public var revision: Int

    public init(hostName: String, queue: [JamTrack] = [], currentIndex: Int? = nil, isPlaying: Bool = false,
                positionSeconds: Double = 0, hostTimeMs: Int64 = 0, addedBy: [String?] = [], guests: [JamGuest] = [],
                revision: Int = 0) {
        self.hostName = hostName; self.queue = queue; self.currentIndex = currentIndex; self.isPlaying = isPlaying
        self.positionSeconds = positionSeconds; self.hostTimeMs = hostTimeMs; self.addedBy = addedBy
        self.guests = guests; self.revision = revision
    }

    public var current: JamTrack? { currentIndex.flatMap { queue.indices.contains($0) ? queue[$0] : nil } }

    /// The songs after the one playing.
    public var upcoming: ArraySlice<JamTrack> {
        guard let currentIndex, currentIndex + 1 < queue.count else { return [] }
        return queue[(currentIndex + 1)...]
    }

    /// Where the song should be now, by the host's clock.
    public func expectedPosition(atHostTimeMs now: Int64) -> Double {
        guard isPlaying else { return positionSeconds }
        let elapsed = Double(now - hostTimeMs) / 1000
        let position = positionSeconds + max(0, elapsed)
        if let duration = current?.durationSeconds, duration > 0 { return min(position, duration) }
        return position
    }
}

/// What a guest asks the host to change in the queue. Positions are checked against the song id, so
/// an edit made on a queue that has changed in the meantime is dropped instead of hitting another song.
public enum JamEdit: Codable, Sendable, Equatable {
    /// `next`: right after the song playing; otherwise at the end.
    case add(tracks: [JamTrack], next: Bool)
    /// Position in the whole queue. The song playing can't be removed.
    case remove(position: Int, trackId: String)
    /// Like SwiftUI's onMove on the upcoming songs: `from` and `to` count from the first upcoming song.
    case move(from: Int, to: Int, trackId: String)
}

public enum JamMessage: Codable, Sendable, Equatable {
    // Guest → host (the guest's name and app version travel in the stream's opening, see JamOpening)
    case ping(guestTimeMs: Int64)
    case edit(JamEdit)
    case search(requestId: Int, text: String)
    case albumTracks(requestId: Int, albumId: String)
    // Host → guest
    case welcome(guestId: String)
    case pong(guestTimeMs: Int64, hostTimeMs: Int64)
    case state(JamRoomState)
    case searchResults(requestId: Int, tracks: [JamTrack], albums: [JamAlbum])
    case tracks(requestId: Int, tracks: [JamTrack])
    /// The host said no (room full, old app...) or closed the room. The guest shows the reason.
    case refused(reason: String)
    case closed(reason: String)
}

/// Asks the host for part of a file (a song or a cover), on a stream of its own.
public struct JamStreamRequest: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case audio, cover }
    public var kind: Kind
    /// Song id for audio, album id for a cover.
    public var id: String
    public var offset: Int64
    /// Bytes wanted; nil for "to the end".
    public var length: Int64?

    public init(kind: Kind, id: String, offset: Int64 = 0, length: Int64? = nil) {
        self.kind = kind; self.id = id; self.offset = offset; self.length = length
    }
}

/// The host's answer before the bytes: the whole size of the file and what kind of file it is.
public struct JamStreamResponse: Codable, Sendable, Equatable {
    public var ok: Bool
    public var totalLength: Int64
    public var contentType: String?
    public var message: String?

    public init(ok: Bool, totalLength: Int64 = 0, contentType: String? = nil, message: String? = nil) {
        self.ok = ok; self.totalLength = totalLength; self.contentType = contentType; self.message = message
    }
}

/// The first frame of every stream a guest opens: the room's conversation (one per guest), or a
/// request for a piece of a file (as many as needed, side by side).
public enum JamOpening: Codable, Sendable, Equatable {
    case control(name: String, version: Int)
    case media(JamStreamRequest)
}
