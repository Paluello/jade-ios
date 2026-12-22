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
        parts.append(String(localized: "\(trackCount) brani"))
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
    /// Why the server dropped this copy (Jade-Server 1.3+): peer_offline, peer_rejected, peer_queue_too_long, ...
    public let problem: String?
    public let problemDetail: String?
    public let freeSlot: Bool?
    public let queueLength: Int?

    /// Where the copy comes from, in one short line.
    public var origin: String {
        // The server names this source in Italian only.
        let name = source == "import" ? String(localized: "Cartella di importazione") : sourceName ?? "Server"
        return username.isEmpty ? name : "\(name) · \(username)"
    }
}

/// What a request waits for (Jade-Server 1.3+): another user's queue, or a service that is down.
public struct RequestWait: Decodable, Sendable, Hashable {
    public let kind: String
    public let username: String?
    public let place: Int?
    public let service: String?
    public let since: String?
    public let giveUpAt: String?

    public var isRemoteQueue: Bool { kind == "remote_queue" }
    public var isService: Bool { kind == "service" }
    public var giveUpDate: Date? { giveUpAt.flatMap(AlbumRequest.parseDate) }
}

/// One line of a request's story. `data` holds plain values (names, numbers, codes) as text.
public struct RequestEvent: Decodable, Sendable, Hashable {
    public let at: String?
    public let kind: String
    public let data: [String: String]

    public var date: Date? { at.flatMap(AlbumRequest.parseDate) }

    enum CodingKeys: String, CodingKey { case at, kind, data }

    struct AnyValue: Decodable {
        let text: String?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) { text = value }
            else if let value = try? container.decode(Int.self) { text = String(value) }
            else if let value = try? container.decode(Double.self) { text = String(value) }
            else if let value = try? container.decode(Bool.self) { text = value ? "true" : "false" }
            else { text = nil }
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        at = try container.decodeIfPresent(String.self, forKey: .at)
        kind = try container.decode(String.self, forKey: .kind)
        let raw = try container.decodeIfPresent([String: AnyValue].self, forKey: .data) ?? [:]
        data = raw.compactMapValues(\.text)
    }

    public init(at: String?, kind: String, data: [String: String]) {
        self.at = at; self.kind = kind; self.data = data
    }
}

/// Whether Soulseek, Jellyfin and the disk work right now (`GET /status`, Jade-Server 1.3+).
public struct ServerStatus: Decodable, Sendable, Equatable {
    public struct Soulseek: Decodable, Sendable, Equatable {
        public let enabled: Bool
        public let reachable: Bool
        public let loggedIn: Bool
    }
    public struct Jellyfin: Decodable, Sendable, Equatable {
        public let reachable: Bool
    }
    public struct Disk: Decodable, Sendable, Equatable {
        public let freeBytes: Int64?
    }
    public let soulseek: Soulseek
    public let jellyfin: Jellyfin
    public let disk: Disk

    /// One sentence for the bar on top of Requests, or nil when everything works.
    public var problem: String? {
        if soulseek.enabled && !soulseek.reachable { return String(localized: "slskd non risponde. Le richieste aspettano che torni.") }
        if soulseek.enabled && !soulseek.loggedIn { return String(localized: "Soulseek non è collegato. Le richieste aspettano che torni.") }
        if !jellyfin.reachable { return String(localized: "Jellyfin non risponde: gli album arrivati non si vedono ancora.") }
        if let free = disk.freeBytes, free < 2_000_000_000 { return String(localized: "Sul server restano meno di 2 GB liberi.") }
        return nil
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
    /// Jade-Server 1.3+: what it waits for, every copy found (with why it was dropped), and its story.
    public let wait: RequestWait?
    public let attempts: Int?
    public let copies: [RequestCandidate]?
    public let events: [RequestEvent]?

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
        let album: OwnedAlbum?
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
    /// Where the play started from ("mix:<id>"); left out when unknown. Servers before 1.6 ignore it.
    public let context: String?

    public init(trackId: String, startedAt: Date, secondsPlayed: Double, durationSeconds: Double?, skipped: Bool,
                source: String = "jade-ios", context: String? = nil) {
        self.trackId = trackId; self.startedAt = startedAt; self.secondsPlayed = secondsPlayed
        self.durationSeconds = durationSeconds; self.skipped = skipped; self.source = source; self.context = context
    }
}

struct PlaysAccepted: Decodable {
    let accepted: Int
}

// MARK: - Suggestions

/// Why a song is suggested, as the server says it. `text` turns it into a short sentence in the app language.
public struct SuggestionReason: Decodable, Sendable, Hashable {
    public let kind: String
    public let artist: String?
    public let tag: String?
    public let months: Int?
    public let relation: String?
    /// `similar_track`, `sounds_like`, `played_with`: the song it is close to.
    public let track: String?
    /// `time_of_day`: morning, afternoon, evening or night.
    public let daypart: String?
    /// `mood`: chill, energy, focus, melancholy or party.
    public let mood: String?

    public init(kind: String, artist: String? = nil, tag: String? = nil, months: Int? = nil, relation: String? = nil,
                track: String? = nil, daypart: String? = nil, mood: String? = nil) {
        self.kind = kind; self.artist = artist; self.tag = tag; self.months = months; self.relation = relation
        self.track = track; self.daypart = daypart; self.mood = mood
    }

    /// Mood keys of Jade-Server's mixes, as the app says them.
    public static func moodName(_ key: String) -> String? {
        switch key {
        case "chill": String(localized: "tranquillo")
        case "energy": String(localized: "carico")
        case "focus": String(localized: "per concentrarsi")
        case "melancholy": String(localized: "malinconico")
        case "party": String(localized: "da festa")
        default: nil
        }
    }

    /// One line under the song. Nil when there is nothing worth saying (the song a radio starts from).
    public var text: String? {
        switch kind {
        case "favorite": return String(localized: "Tra i tuoi brani piaciuti")
        case "top": return artist.map { String(localized: "Ascolti spesso \($0)") } ?? String(localized: "Lo ascolti spesso")
        case "similar": return artist.map { String(localized: "Chi ascolta \($0) ascolta anche questo") }
        case "related":
            guard let artist else { return nil }
            switch relation {
            case "member of band", "subgroup", "is person": return String(localized: "Legato a \(artist)")
            case "collaboration": return String(localized: "Ha collaborato con \(artist)")
            default: return String(localized: "Collegato a \(artist)")
            }
        case "tags":
            if let artist, let tag { return String(localized: "Come \(artist): \(tag)") }
            return artist.map { String(localized: "Simile a \($0)") }
        case "genre": return tag.map { String(localized: "Perché ascolti \($0)") }
        case "rediscover":
            guard let months else { return String(localized: "Non lo ascolti da un po'") }
            return months >= 12 ? String(localized: "Non lo ascolti da più di un anno") : String(localized: "Non lo ascolti da \(months) mesi")
        case "similar_track":
            if let track, let artist { return String(localized: "Simile a \(track) di \(artist)") }
            return track.map { String(localized: "Simile a \($0)") }
        case "sounds_like":
            if let track, let artist { return String(localized: "Suona come \(track) di \(artist)") }
            return track.map { String(localized: "Suona come \($0)") }
        case "played_with": return track.map { String(localized: "Lo ascolti spesso insieme a \($0)") }
        case "more_from": return artist.map { String(localized: "Altro di \($0)") }
        case "time_of_day":
            switch daypart {
            case "morning": return String(localized: "Lo ascolti spesso la mattina")
            case "afternoon": return String(localized: "Lo ascolti spesso il pomeriggio")
            case "evening": return String(localized: "Lo ascolti spesso la sera")
            case "night": return String(localized: "Lo ascolti spesso di notte")
            default: return nil
            }
        case "mood": return mood.flatMap(Self.moodName).map { String(localized: "Per un momento \($0)") }
        case "on_repeat": return String(localized: "Lo stai ascoltando di continuo")
        case "top_genre": return String(localized: "Dal tuo genere più ascoltato")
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

/// An album the server found in the library, and how: "musicbrainz" (same id), "name" or "folder".
public struct OwnedAlbum: Codable, Sendable, Equatable, Hashable {
    public let name: String
    public let artist: String
    public let how: String
    public let albumId: String?

    public init(name: String, artist: String, how: String, albumId: String? = nil) {
        self.name = name
        self.artist = artist
        self.how = how
        self.albumId = albumId
    }
}

/// `GET /library/checkup`: albums in the library more than once, Jade imports that lost songs, stuck requests.
public struct LibraryCheckup: Decodable, Sendable, Equatable {
    public let duplicates: [DuplicateAlbum]
    public let damaged: [DamagedAlbum]
    public let stuck: [StuckRequest]
    /// False until the library index has run once with this server version (it didn't save file paths before).
    public let pathsKnown: Bool
    public let indexedAt: String?
    public let indexing: Bool
    public let trashDays: Int

    public var problemCount: Int { duplicates.count + damaged.count + stuck.count }
}

public struct DuplicateAlbum: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public let artist: String
    public let title: String
    /// "musicbrainz" when the copies share a MusicBrainz id, "name" when only the names match.
    public let reason: String
    /// Best copy first: the one the server recommends keeping.
    public let copies: [DuplicateCopy]

    public var id: String { copies.map { $0.id ?? $0.albumId ?? $0.name }.joined(separator: "|") }
}

public struct DuplicateCopy: Decodable, Sendable, Equatable, Hashable {
    public struct JadeImport: Decodable, Sendable, Equatable, Hashable {
        public let requestId: Int
        public let at: String?
    }

    /// The folder, relative to the music folder; nil when the server can't find it on disk.
    public let id: String?
    public let name: String
    public let artist: String
    public let albumId: String?
    public let tracks: Int
    public let formats: [String]
    public let sizeBytes: Int64
    public let recommended: Bool
    public let addedByJade: JadeImport?
    public let canMove: Bool
}

public struct DamagedAlbum: Decodable, Sendable, Equatable, Hashable, Identifiable {
    /// "incomplete" (songs missing) or "missing" (the folder is gone).
    public let kind: String
    public let requestId: Int
    public let artist: String
    public let title: String
    public let expected: Int
    public let found: Int

    public var id: Int { requestId }
}

public struct StuckRequest: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public let requestId: Int
    public let artist: String
    public let title: String
    public let state: String
    public let since: String

    public var id: Int { requestId }
}

public struct MovedCopy: Decodable, Sendable, Equatable {
    public let folder: String
    public let batch: String
}

struct MovedCopies: Decodable {
    let moved: [MovedCopy]
}

/// A copy moved to the server's trash from the checkup: it can go back until `daysLeft` reaches 0.
public struct TrashItem: Decodable, Sendable, Equatable, Hashable, Identifiable {
    public let batch: String
    public let folder: String
    public let movedAt: String?
    public let daysLeft: Int

    public var id: String { batch + "/" + folder }
}

struct TrashList: Decodable {
    let items: [TrashItem]
}

// MARK: - Lyrics

/// What Jade-Server found out about a song's lyrics (`GET /lyrics/tracks/{id}`, server 1.4 and later).
public struct LyricsReport: Decodable, Sendable, Equatable {
    /// ok, added, improved, replaced, doubtful, missing, instrumental, unchecked
    public let status: String
    /// Why the lyrics look wrong: too_long, other_length, other_title, other_artist, differs, instrumental, listeners.
    public let reasons: [String]

    public init(status: String, reasons: [String]) {
        self.status = status
        self.reasons = reasons
    }

    /// Kept, but probably another song's (or another version's): the app shows a warning.
    public var isDoubtful: Bool { status == "doubtful" }

    /// One sentence on why, for the warning.
    public var explanation: String {
        if reasons.contains("instrumental") { return String(localized: "Per l'archivio dei testi questo brano è strumentale.") }
        if reasons.contains("too_long") || reasons.contains("other_length") {
            return String(localized: "Il testo sembra di un'altra versione: non torna con la durata del brano.")
        }
        if reasons.contains("other_title") || reasons.contains("other_artist") {
            return String(localized: "Il file del testo dice un altro titolo o un altro artista.")
        }
        if reasons.contains("listeners") { return String(localized: "Chi l'ha aperto l'ha chiuso subito, e non c'è una versione migliore.") }
        return String(localized: "Jade-Server non è sicuro che sia il testo giusto.")
    }
}

/// Songs whose lyrics the server added or replaced since the last time the app asked.
public struct LyricsChanges: Decodable, Sendable, Equatable {
    public let trackIds: [String]
    /// Pass it as `since` next time.
    public let until: String

    public init(trackIds: [String], until: String) {
        self.trackIds = trackIds
        self.until = until
    }
}

struct SignalRecorded: Decodable {
    let recorded: Bool
}

/// One of the mixes Jade-Server made for the person (`GET /mixes`): a playlist with a reason to exist,
/// the same for its whole period (until `expiresAt`). The first one, or the one marked `featured`, is today's.
public struct MixSummary: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    /// daily, mood, genre-top, weekly, rediscover, time-of-day… Unknown kinds are shown like any other mix.
    public let kind: String
    public let title: String
    public let subtitle: String?
    /// One line on why the mix exists ("Calmo, per la sera, dai tuoi cantautori").
    public let description: String?
    /// A stable key (chill, energy, focus, melancholy, party…) the app turns into a colour.
    public let mood: String?
    /// "ok", "learning" or "empty", as for the suggestions.
    public let status: String?
    public let trackCount: Int?
    /// Up to 4 Jellyfin song ids, for the covers on the card.
    public let coverTrackIds: [String]?
    public let featured: Bool?
    public let updatedAt: String?
    public let expiresAt: String?

    public init(id: String, kind: String, title: String, subtitle: String? = nil, description: String? = nil,
                mood: String? = nil, status: String? = "ok", trackCount: Int? = nil, coverTrackIds: [String]? = nil,
                featured: Bool? = nil, updatedAt: String? = nil, expiresAt: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.subtitle = subtitle; self.description = description
        self.mood = mood; self.status = status; self.trackCount = trackCount; self.coverTrackIds = coverTrackIds
        self.featured = featured; self.updatedAt = updatedAt; self.expiresAt = expiresAt
    }

    public var isReady: Bool { status == nil || status == "ok" }
}

public struct MixList: Decodable, Sendable, Equatable {
    public let mixes: [MixSummary]
}

/// `GET /mixes/{id}`: the mix with its songs, each with the reason it was picked.
public struct MixDetail: Decodable, Sendable, Equatable {
    public let mix: MixSummary
    public let tracks: [SuggestedTrack]

    enum CodingKeys: String, CodingKey { case tracks }

    public init(from decoder: Decoder) throws {
        mix = try MixSummary(from: decoder)
        tracks = try decoder.container(keyedBy: CodingKeys.self).decode([SuggestedTrack].self, forKey: .tracks)
    }
}

/// `GET /mixes/options`: what "Crea un mix" can ask for.
public struct MixOptions: Decodable, Sendable, Equatable {
    public struct Mood: Decodable, Sendable, Hashable { public let key: String; public let name: String }
    public struct Genre: Decodable, Sendable, Hashable { public let key: String; public let name: String; public let trackCount: Int? }
    public let moods: [Mood]
    public let genres: [Genre]
    public let minutes: [Int]
}

/// Where "Crea un mix" starts from: a genre (its key), an artist (by name) or your most played songs.
public enum MixSeed: Sendable, Hashable {
    case genre(String), artist(String), top

    var json: [String: String] {
        switch self {
        case .genre(let key): ["kind": "genre", "value": key]
        case .artist(let name): ["kind": "artist", "value": name]
        case .top: ["kind": "top", "value": ""]
        }
    }
}
