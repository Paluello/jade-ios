import Foundation

/// `GET /api/v1/health`: answered without signing in, it is how the app recognises a Jade-Server.
public struct ServerHealth: Decodable, Sendable, Equatable {
    public let name: String
    public let version: String
    public let jellyfin: String
    public let slskd: String
    /// Where the server looks for copies (import folder and others). Missing on servers before 1.1.
    public let sources: [Source]?

    public struct Source: Decodable, Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String
        public let ok: Bool
    }

    public var jellyfinOK: Bool { jellyfin == "ok" }
    public var slskdOK: Bool { slskd == "ok" }
}

public struct ServerUser: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let isAdmin: Bool
}

struct LoginResponse: Decodable {
    let token: String
    let user: ServerUser
}

/// An album in the MusicBrainz catalog (a "release group").
public struct CatalogAlbum: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let artist: String
    public let artistId: String?
    public let year: Int?
    public let type: String?
    public let secondaryTypes: [String]?
    public let coverUrl: String?
    public let inLibrary: Bool?
    public let requestId: Int?
    public let requestState: String?

    public var coverURL: URL? { coverUrl.flatMap(URL.init(string:)) }
    public var isRequested: Bool { requestId != nil }
    /// "Album", "EP · Live", ...
    public var kind: String {
        ([type] + (secondaryTypes ?? []).map(Optional.some)).compactMap { $0 }.joined(separator: " · ")
    }
}

public struct CatalogArtist: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let disambiguation: String?
    public let country: String?
    public let imageUrl: String?

    public var imageURL: URL? { imageUrl.flatMap(URL.init(string:)) }
}

public struct CatalogTrack: Decodable, Sendable, Hashable {
    public let disc: Int
    public let position: Int
    public let title: String
    public let lengthMs: Int?
    public let artist: String?

    public var durationSeconds: Double? { lengthMs.map { Double($0) / 1000 } }
}

public struct Edition: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let date: String?
    public let country: String?
    public let status: String?
    public let disambiguation: String?
    public let formats: [String]?
    public let trackCount: Int
    public let tracks: [CatalogTrack]

    /// "2024 · GB · CD · 11 brani"
    public var summary: String {
        var parts: [String] = []
        if let date, date.count >= 4 { parts.append(String(date.prefix(4))) }
        if let country { parts.append(country) }
        if let formats, !formats.isEmpty { parts.append(formats.joined(separator: "+")) }
        parts.append("\(trackCount) brani")
        if let disambiguation { parts.append(disambiguation) }
        return parts.joined(separator: " · ")
    }
}

public struct CatalogAlbumDetail: Decodable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let artist: String
    public let year: Int?
    public let coverUrl: String?
    public let editions: [Edition]
    public let defaultEditionId: String?
    public let inLibrary: Bool?
    public let requestId: Int?

    public var coverURL: URL? { coverUrl.flatMap(URL.init(string:)) }
    public var defaultEdition: Edition? { editions.first { $0.id == defaultEditionId } ?? editions.first }
}

public struct CatalogArtistDetail: Decodable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let imageUrl: String?
    public let albums: [CatalogAlbum]

    public var imageURL: URL? { imageUrl.flatMap(URL.init(string:)) }
}

public struct SearchAlbumsResponse: Decodable, Sendable {
    public let albums: [CatalogAlbum]
}

public struct SearchArtistsResponse: Decodable, Sendable {
    public let artists: [CatalogArtist]
}

/// A song from the catalog, with the album it comes from (the one to request).
public struct CatalogSong: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    public let artist: String
    public let lengthMs: Int?
    public let album: CatalogAlbum

    public var durationSeconds: Double? { lengthMs.map { Double($0) / 1000 } }
}

public struct SearchTracksResponse: Decodable, Sendable {
    public let tracks: [CatalogSong]
}

/// One copy of the album found in one of the server's sources.
public struct RequestCandidate: Decodable, Sendable, Identifiable, Hashable {
    public let id: Int
    /// The source id ("import"…) and its name for people. Missing on servers before 1.1.
    public let source: String?
    public let sourceName: String?
    public let username: String
    public let folder: String
    public let format: String
    public let trackCount: Int
    public let sizeBytes: Int
    public let score: Double
    public let autoOk: Bool
    public let status: String

    /// Where the copy comes from, in one short line.
    public var origin: String {
        let name = sourceName ?? "Server"
        return username.isEmpty ? name : "\(name) · \(username)"
    }
}

public struct RequestChecks: Decodable, Sendable, Hashable {
    public let tracksMatch: Bool?
    public let durationsOk: Bool?
    public let tagged: Bool?
    public let cover: Bool?
    public let jellyfinRefreshed: Bool?
}

public struct AlbumRequest: Decodable, Sendable, Identifiable, Hashable {
    public struct Owner: Decodable, Sendable, Hashable {
        public let id: String
        public let name: String?
    }

    public enum State: String, Sendable {
        case queued, searching, downloading, verifying, importing, refreshing
        case needsPick = "needs_pick"
        case awaitingApproval = "awaiting_approval"
        case approved, rejected, failed, cancelled
        case unknown
    }

    public let id: Int
    public let user: Owner
    public let state: String
    public let releaseGroupId: String
    public let releaseId: String
    public let artist: String
    public let title: String
    public let year: Int?
    public let trackCount: Int
    public let coverUrl: String?
    public let stepDetail: String?
    public let progress: Double?
    public let errorCode: String?
    public let errorMessage: String?
    public let checks: RequestChecks?
    public let rejectReason: String?
    public let createdAt: String?
    public let updatedAt: String?
    public let finishedAt: String?
    public let source: RequestCandidate?
    public let candidates: [RequestCandidate]?
    public let tracks: [CatalogTrack]?

    public var status: State { State(rawValue: state) ?? .unknown }
    public var coverURL: URL? { coverUrl.flatMap(URL.init(string:)) }

    /// The server is still working on it.
    public var isWorking: Bool {
        [.queued, .searching, .downloading, .verifying, .importing, .refreshing].contains(status)
    }

    public var finishedDate: Date? { (finishedAt ?? updatedAt).flatMap(Self.parseDate) }

    static func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

public struct RequestList: Decodable, Sendable {
    public let requests: [AlbumRequest]
}

public struct CreateRequestResponse: Decodable, Sendable {
    public let created: Bool
    public let request: AlbumRequest
}

public struct RequestSummary: Decodable, Sendable, Equatable {
    public let awaitingApproval: Int
    public let needsPick: Int
    public let active: Int
    public let failed: Int

    public init(awaitingApproval: Int = 0, needsPick: Int = 0, active: Int = 0, failed: Int = 0) {
        self.awaitingApproval = awaitingApproval
        self.needsPick = needsPick
        self.active = active
        self.failed = failed
    }

    /// Requests waiting for the person: the yellow number on the Requests tile.
    public var needsYou: Int { awaitingApproval + needsPick }
}

struct APIErrorBody: Decodable {
    struct Detail: Decodable {
        let code: String
        let message: String
    }
    let error: Detail
}

/// One play sent to Jade-Server: which song, when, for how long, and whether it was skipped.
public struct PlayUpload: Encodable, Sendable, Equatable {
    public let trackId: String
    public let startedAt: Date
    public let secondsPlayed: Double
    public let durationSeconds: Double?
    public let skipped: Bool
    public let source: String

    public init(trackId: String, startedAt: Date, secondsPlayed: Double, durationSeconds: Double?, skipped: Bool, source: String = "jade-ios") {
        self.trackId = trackId; self.startedAt = startedAt; self.secondsPlayed = secondsPlayed
        self.durationSeconds = durationSeconds; self.skipped = skipped; self.source = source
    }
}

struct PlaysAccepted: Decodable {
    let accepted: Int
}

// MARK: - Suggestions

/// Why a song is suggested, as the server says it. `text` turns it into a short Italian sentence.
public struct SuggestionReason: Decodable, Sendable, Hashable {
    public let kind: String
    public let artist: String?
    public let tag: String?
    public let months: Int?
    public let relation: String?

    public init(kind: String, artist: String? = nil, tag: String? = nil, months: Int? = nil, relation: String? = nil) {
        self.kind = kind; self.artist = artist; self.tag = tag; self.months = months; self.relation = relation
    }

    /// One line under the song. Nil when there is nothing worth saying (the song a radio starts from).
    public var text: String? {
        switch kind {
        case "favorite": return "Tra i tuoi brani piaciuti"
        case "top": return artist.map { "Ascolti spesso \($0)" } ?? "Lo ascolti spesso"
        case "similar": return artist.map { "Chi ascolta \($0) ascolta anche questo" }
        case "related":
            guard let artist else { return nil }
            switch relation {
            case "member of band", "subgroup", "is person": return "Legato a \(artist)"
            case "collaboration": return "Ha collaborato con \(artist)"
            default: return "Collegato a \(artist)"
            }
        case "tags":
            if let artist, let tag { return "Come \(artist): \(tag)" }
            return artist.map { "Simile a \($0)" }
        case "genre": return tag.map { "Perché ascolti \($0)" }
        case "rediscover":
            guard let months else { return "Non lo ascolti da un po'" }
            return months >= 12 ? "Non lo ascolti da più di un anno" : "Non lo ascolti da \(months) mesi"
        case "same_artist": return nil
        case "seed": return nil
        default: return nil
        }
    }
}

public struct SuggestedTrack: Decodable, Sendable, Hashable, Identifiable {
    public let trackId: String
    public let name: String
    public let artist: String
    public let albumId: String?
    public let because: SuggestionReason
    public var id: String { trackId }
}

public struct SuggestionList: Decodable, Sendable, Equatable {
    /// "ok"; "learning" when there aren't enough plays yet; "empty" when there is nothing to suggest.
    public let status: String
    public let tracks: [SuggestedTrack]

    public var isLearning: Bool { status == "learning" }
}

/// `GET /library/health`: how much of the library is linked to MusicBrainz.
public struct LibraryHealth: Decodable, Sendable, Equatable {
    public struct Linked: Decodable, Sendable, Equatable {
        public let recording: Int
        public let artist: Int
        public let releaseGroup: Int
    }
    public struct Artists: Decodable, Sendable, Equatable {
        public let total: Int
        public let profiled: Int
    }
    public struct UnlinkedAlbum: Decodable, Sendable, Equatable, Hashable {
        public let album: String
        public let albumArtist: String
        public let tracks: Int
    }

    public let tracks: Int
    public let linked: Linked
    public let artists: Artists
    public let unlinkedAlbums: [UnlinkedAlbum]
    public let indexedAt: String?
    public let indexing: Bool

    /// Share of songs whose artist is linked, from 0 to 1.
    public var linkedShare: Double { tracks == 0 ? 0 : Double(linked.artist) / Double(tracks) }
}

/// `GET /plays/summary`: the plays the server has received from the apps.
public struct PlaysSummary: Decodable, Sendable, Equatable {
    public let total: Int
    public let counted: Int
    public let skipped: Int
    public let countedLast24h: Int
    public let lastPlayedAt: String?
}

/// "Non mi interessa": something the person doesn't want suggested again.
public struct HiddenSuggestion: Decodable, Sendable, Hashable, Identifiable {
    public let kind: String
    public let key: String
    public let label: String
    public var id: String { kind + ":" + key }
}

struct HiddenList: Decodable {
    let items: [HiddenSuggestion]
}
