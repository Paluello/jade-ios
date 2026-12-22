import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import JellyfinKit

/// A pretend Jade-Server for the demo mode (`-JadeDemo`, screenshots): answers every call with invented data,
/// never touches the network. The albums are the ones of the demo library, plus a few to request.
public struct DemoServerTransport: HTTPTransport {
    public static let baseURL = URL(string: "http://192.168.1.20:8484")!
    public static let link = JadeServerLink(baseURL: baseURL, token: "demo",
                                            user: ServerUser(id: "demo", name: "mattia", isAdmin: true))

    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? Self.baseURL
        let path = url.path.replacingOccurrences(of: "/api/v1/", with: "")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let method = request.httpMethod ?? "GET"
        let (status, body) = Self.answer(method: method, path: path, query: query)
        let data = try JSONSerialization.data(withJSONObject: body)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        return (data, response)
    }

    static func answer(method: String, path: String, query: [URLQueryItem]) -> (Int, Any) {
        let type = query.first { $0.name == "type" }?.value
        let english = query.contains { $0.name == "lang" && $0.value == "en" }
        let mixes = mixes(english: english)
        switch (method, path) {
        case ("GET", "health"): return (200, health)
        case ("POST", "auth/jellyfin"): return (200, ["token": "demo", "user": ["id": "demo", "name": "mattia", "isAdmin": true]])
        case ("GET", "catalog/search"):
            switch type {
            case "artist": return (200, ["artists": artists])
            case "track": return (200, ["tracks": songs])
            default: return (200, ["albums": albums])
            }
        case ("GET", "requests"): return (200, ["requests": requests])
        case ("GET", "requests/summary"):
            return (200, ["awaitingApproval": 1, "needsPick": 1, "active": 2, "failed": 0])
        case ("GET", "status"):
            return (200, ["soulseek": ["enabled": true, "reachable": true, "loggedIn": true],
                          "jellyfin": ["reachable": true], "disk": ["freeBytes": 4_800_000_000_000]])
        case ("GET", "suggestions/for-you"): return (200, ["status": "ok", "tracks": forYou])
        case ("GET", "suggestions/rediscover"): return (200, ["status": "ok", "tracks": rediscover])
        case ("GET", "suggestions/radio"): return (200, ["status": "ok", "tracks": forYou + rediscover])
        case ("GET", "suggestions/hidden"): return (200, ["items": [["kind": "artist", "key": "Gino Ferla", "label": "Gino Ferla"]]])
        case ("GET", "mixes"): return (200, ["generatedAt": iso(-3_600), "mixes": mixes.map(\.summary)])
        case ("GET", "mixes/options"):
            return (200, ["moods": [["key": "chill", "name": english ? "Chill" : "Tranquillo"], ["key": "energy", "name": english ? "Energetic" : "Carico"],
                                    ["key": "focus", "name": english ? "Focused" : "Concentrato"], ["key": "melancholy", "name": english ? "Melancholic" : "Malinconico"],
                                    ["key": "party", "name": english ? "Party" : "Festa"]],
                          "genres": [["key": "cantautorato", "name": english ? "Singer-songwriter" : "Cantautorato", "trackCount": 412],
                                     ["key": "indie-folk", "name": "Indie folk", "trackCount": 188],
                                     ["key": "punk", "name": "Punk", "trackCount": 96]],
                          "minutes": [30, 60, 120]])
        case ("POST", "mixes"):
            var body = mixes[0].summary
            body["id"] = "demo-mix-custom"; body["kind"] = "custom"; body["title"] = english ? "Chill singer-songwriters" : "Cantautori tranquilli"
            body["featured"] = false
            body["tracks"] = mixes[0].tracks
            return (200, body)
        case ("GET", "library/health"): return (200, libraryHealth)
        case ("GET", "library/checkup"): return (200, checkup)
        case ("GET", "library/trash"): return (200, ["items": [] as [Any]])
        case ("GET", "plays/summary"):
            return (200, ["total": 1284, "counted": 1131, "skipped": 153, "countedLast24h": 37, "lastPlayedAt": iso(-600)])
        case ("POST", "plays"): return (200, ["accepted": 0])
        case ("GET", "lyrics/changes"): return (200, ["trackIds": [] as [String], "until": iso(0)])
        case ("POST", "lyrics/signals"): return (202, ["recorded": true])
        case ("POST", "library/index"), ("POST", "suggestions/hidden"): return (200, ["ok": true])
        default:
            break
        }
        if method == "GET", path.hasPrefix("catalog/albums/") {
            let id = String(path.dropFirst("catalog/albums/".count))
            return (200, albumDetail(id: id))
        }
        if method == "DELETE", path.hasPrefix("mixes/") { return (204, [String: Any]()) }
        if path.hasPrefix("mixes/") {
            let id = String(path.dropFirst("mixes/".count)).replacingOccurrences(of: "/refresh", with: "")
            if let mix = mixes.first(where: { ($0.summary["id"] as? String) == id }) {
                var body = mix.summary
                body["tracks"] = mix.tracks
                return (200, body)
            }
        }
        if method == "GET", path.hasPrefix("lyrics/tracks/") {
            return (200, ["status": "ok", "reasons": [] as [String]])
        }
        if method == "GET", path.hasPrefix("catalog/artists/") {
            return (200, ["id": "demo-mb-bigthief", "name": "Vento Basso", "albums": albums])
        }
        if path.hasPrefix("requests/"), let id = Int(path.dropFirst("requests/".count).prefix { $0.isNumber }),
           let found = requests.first(where: { ($0["id"] as? Int) == id }) {
            return (200, found)
        }
        return (404, ["error": ["code": "not_found", "message": "Non c'è nella demo."]])
    }

    // MARK: - Data

    static func iso(_ secondsFromNow: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date().addingTimeInterval(secondsFromNow))
    }

    static var health: [String: Any] {
        [
            "name": "Jade-Server", "version": "1.7.0", "jellyfin": "ok", "slskd": "disabled",
            "sources": [["id": "import", "name": "Cartella di importazione", "ok": true]],
        ]
    }

    static var artists: [[String: Any]] {
        [
            ["id": "demo-mb-bigthief", "name": "Vento Basso", "disambiguation": "Indie folk band from Bologna", "country": "IT"],
        ]
    }

    static func album(_ id: String, _ title: String, _ year: Int, inLibrary: Bool = false,
                      requestId: Int? = nil, requestState: String? = nil, type: String = "Album") -> [String: Any] {
        var value: [String: Any] = ["id": id, "title": title, "artist": "Vento Basso", "artistId": "demo-mb-bigthief",
                                    "year": year, "type": type, "inLibrary": inLibrary]
        if let requestId { value["requestId"] = requestId }
        if let requestState { value["requestState"] = requestState }
        return value
    }

    static var albums: [[String: Any]] {
        [
            album("demo-rg-dragon", "Montagna calda", 2022, inLibrary: true),
            album("demo-rg-capacity", "Capienza", 2017, requestId: 41, requestState: "awaiting_approval"),
            album("demo-rg-twohands", "Due mani", 2019),
            album("demo-rg-ufof", "Luci sul lago", 2019),
            album("demo-rg-masterpiece", "Capolavoro", 2016),
        ]
    }

    static var songs: [[String: Any]] {
        [
            ["id": "demo-rec-1", "title": "Niente", "artist": "Vento Basso", "lengthMs": 366_000, "album": albums[2]],
            ["id": "demo-rec-2", "title": "Paolo", "artist": "Vento Basso", "lengthMs": 255_000, "album": albums[4]],
            ["id": "demo-rec-3", "title": "Canneti", "artist": "Vento Basso", "lengthMs": 214_000, "album": albums[3]],
        ]
    }

    static let capacityTracks = ["Cose belle", "Sorriso", "Capienza", "Annaffiare", "Sonno", "Squalo",
                                 "Mitologia", "Oggetti", "Elena", "Maria", "Diamanti neri"]

    static func tracks(_ titles: [String]) -> [[String: Any]] {
        titles.enumerated().map { index, title in
            ["disc": 1, "position": index + 1, "title": title, "lengthMs": 160_000 + (index * 37_000) % 140_000]
        }
    }

    static func albumDetail(id: String) -> [String: Any] {
        let summary = albums.first { $0["id"] as? String == id } ?? albums[2]
        let titles = id == "demo-rg-capacity" ? capacityTracks : (1...10).map { "Brano \($0)" }
        var detail: [String: Any] = [
            "id": summary["id"] ?? id, "title": summary["title"] ?? "", "artist": "Vento Basso", "year": summary["year"] ?? 2019,
            "defaultEditionId": "\(id)-ed",
            "inLibrary": summary["inLibrary"] ?? false,
            "editions": [[
                "id": "\(id)-ed", "title": summary["title"] ?? "", "date": "\(summary["year"] ?? 2019)", "country": "XW",
                "status": "Official", "formats": ["Digital Media"], "trackCount": titles.count, "tracks": tracks(titles),
            ]],
        ]
        if let requestId = summary["requestId"] { detail["requestId"] = requestId }
        return detail
    }

    static var importSource: [String: Any] {
        [
            "id": 1, "source": "import", "sourceName": "Cartella di importazione", "username": "",
            "folder": "Vento Basso - Capienza (2017) [FLAC]", "format": "flac", "trackCount": 11,
            "sizeBytes": 312_000_000, "score": 0.97, "autoOk": true, "status": "picked",
        ]
    }

    static func copy(_ id: Int, _ user: String, _ folder: String, status: String, problem: String? = nil,
                     detail: String? = nil, free: Bool = false, queue: Int = 0, format: String = "flac",
                     tracks: Int = 13) -> [String: Any] {
        var value: [String: Any] = [
            "id": id, "source": "soulseek", "sourceName": "Soulseek", "username": user, "folder": folder,
            "format": format, "trackCount": tracks, "sizeBytes": 280_000_000, "score": 70, "autoOk": true,
            "status": status, "freeSlot": free, "queueLength": queue,
        ]
        if let problem { value["problem"] = problem }
        if let detail { value["problemDetail"] = detail }
        return value
    }

    static func event(_ secondsFromNow: TimeInterval, _ kind: String, _ data: [String: Any]) -> [String: Any] {
        ["at": iso(secondsFromNow), "kind": kind, "data": data]
    }

    static var requests: [[String: Any]] {
        let me: [String: Any] = ["id": "demo", "name": "mattia"]
        return [
            [
                "id": 41, "user": me, "state": "awaiting_approval", "releaseGroupId": "demo-rg-capacity",
                "releaseId": "demo-rg-capacity-ed", "artist": "Vento Basso", "title": "Capienza", "year": 2017,
                "trackCount": 11, "createdAt": iso(-3_000), "updatedAt": iso(-1_200), "finishedAt": iso(-1_200),
                "checks": ["tracksMatch": true, "durationsOk": true, "tagged": true, "cover": true, "jellyfinRefreshed": true],
                "source": importSource, "tracks": tracks(capacityTracks),
            ],
            [
                "id": 42, "user": me, "state": "downloading", "releaseGroupId": "demo-rg-exuvia",
                "releaseId": "demo-rg-exuvia-ed", "artist": "Tuono Gentile", "title": "Muta", "year": 2021,
                "trackCount": 13, "progress": 0.0, "stepDetail": "downloading:0/13", "createdAt": iso(-900), "updatedAt": iso(-20),
                "attempts": 2,
                "wait": ["kind": "remote_queue", "username": "corvo_blu", "place": 12, "since": iso(-480), "giveUpAt": iso(1_320)],
                "source": copy(5, "corvo_blu", "Tuono Gentile - Muta (2021) FLAC", status: "tried", free: false, queue: 12),
                "copies": [
                    copy(5, "corvo_blu", "Tuono Gentile - Muta (2021) FLAC", status: "tried", free: false, queue: 12),
                    copy(6, "lucciola", "Muta [24bit]", status: "failed", problem: "peer_rejected", detail: "File not shared."),
                    copy(7, "marmotta88", "Tuono Gentile/Muta", status: "new", free: true, format: "mp3-320"),
                ],
                "events": [
                    event(-900, "search_started", ["text": "Tuono Gentile Muta", "round": 1]),
                    event(-880, "search_done", ["found": 3, "auto": 2]),
                    event(-880, "copy_chosen", ["username": "lucciola", "freeSlot": true]),
                    event(-860, "copy_failed", ["username": "lucciola", "code": "peer_rejected", "reason": "File not shared."]),
                    event(-860, "copy_chosen", ["username": "corvo_blu", "queue": 40]),
                    event(-840, "download_requested", ["username": "corvo_blu"]),
                    event(-480, "waiting_queue", ["username": "corvo_blu", "place": 12]),
                ],
            ],
            [
                "id": 44, "user": me, "state": "needs_pick", "releaseGroupId": "demo-rg-dalla",
                "releaseId": "demo-rg-dalla-ed", "artist": "Marea Bassa", "title": "Sale", "year": 2019,
                "trackCount": 10, "createdAt": iso(-7_200), "updatedAt": iso(-1_800), "attempts": 3,
                "errorCode": "copies_exhausted", "errorMessage": "3 copies were tried and none arrived",
                "copies": [
                    copy(8, "gufo", "Marea Bassa - Sale", status: "failed", problem: "peer_queue_too_long"),
                    copy(9, "airone", "Sale (2019)", status: "failed", problem: "peer_offline"),
                    copy(10, "tasso", "Marea Bassa/Sale", status: "failed", problem: "download_stalled"),
                    copy(11, "volpe", "Sale [MP3]", status: "new", free: true, format: "mp3-v0", tracks: 9),
                ],
                "events": [
                    event(-7_200, "search_started", ["text": "Marea Bassa Sale", "round": 1]),
                    event(-7_190, "search_done", ["found": 4, "auto": 3]),
                    event(-5_400, "copy_failed", ["username": "gufo", "code": "peer_queue_too_long"]),
                    event(-5_390, "copy_failed", ["username": "airone", "code": "peer_offline"]),
                    event(-1_800, "copy_failed", ["username": "tasso", "code": "download_stalled"]),
                    event(-1_800, "needs_you", ["code": "copies_exhausted"]),
                ],
            ],
            [
                "id": 43, "user": ["id": "demo-2", "name": "Giulia"], "state": "queued", "releaseGroupId": "demo-rg-dalla",
                "releaseId": "demo-rg-dalla-ed", "artist": "Lia Montano", "title": "Lia Montano", "year": 1979,
                "trackCount": 9, "createdAt": iso(-300), "updatedAt": iso(-300),
            ],
            [
                "id": 39, "user": me, "state": "approved", "releaseGroupId": "demo-rg-strangeways",
                "releaseId": "demo-rg-strangeways-ed", "artist": "Le Persiane", "title": "Strade strette",
                "year": 1987, "trackCount": 10, "createdAt": iso(-90_000), "updatedAt": iso(-80_000), "finishedAt": iso(-80_000),
            ],
            [
                "id": 37, "user": me, "state": "approved", "releaseGroupId": "demo-rg-alba",
                "releaseId": "demo-rg-alba-ed", "artist": "Ottavio Riva", "title": "Tutto in ordine",
                "year": 2017, "trackCount": 11, "createdAt": iso(-260_000), "updatedAt": iso(-250_000), "finishedAt": iso(-250_000),
            ],
        ]
    }

    // Song ids of the demo library (`seedDemoLibrary`): Le Persiane 1–10, Marea Bassa 11–14, Vento Basso 15–22,
    // Tuono Gentile 23–27, Ottavio Riva 28–32, Gino Ferla 33–36.
    static var forYou: [[String: Any]] {
        [
            ["trackId": "demo-t-9", "name": "Lampioni", "artist": "Le Persiane", "because": ["kind": "favorite"]],
            ["trackId": "demo-t-30", "name": "Mia sorella Irene", "artist": "Ottavio Riva",
             "because": ["kind": "similar", "artist": "Tuono Gentile"]],
            ["trackId": "demo-t-16", "name": "Fiato corto", "artist": "Vento Basso", "because": ["kind": "top", "artist": "Vento Basso"]],
            ["trackId": "demo-t-34", "name": "Il sarto di via Sarpi", "artist": "Gino Ferla", "because": ["kind": "genre", "tag": "cantautorato"]],
            ["trackId": "demo-t-25", "name": "Il peso del cielo", "artist": "Tuono Gentile", "because": ["kind": "top", "artist": "Tuono Gentile"]],
            ["trackId": "demo-t-19", "name": "Montagna calda", "artist": "Vento Basso",
             "because": ["kind": "tags", "artist": "Marea Bassa", "tag": "indie folk"]],
        ]
    }

    /// The demo's mixes: today's in the evening, the top of a genre, the weekly one and the rediscover one.
    static func mixes(english: Bool) -> [(summary: [String: Any], tracks: [[String: Any]])] {
        let daily: [String: Any] = [
            "id": "demo-mix-today", "kind": "today", "title": english ? "Monday evening" : "Lunedì sera", "subtitle": "Le Persiane, Vento Basso, Ottavio Riva",
            "description": english ? "Chill, to switch off: the singer-songwriters you play in the evening, and similar songs you rarely hear."
                : "Tranquillo, per staccare: i cantautori che ascolti la sera e brani simili che senti poco.",
            "mood": "chill", "status": "ok", "trackCount": forYou.count + 2, "featured": true,
            "coverTrackIds": ["demo-t-9", "demo-t-16", "demo-t-30"], "updatedAt": iso(-3_600), "expiresAt": iso(36_000),
        ]
        let genre: [String: Any] = [
            "id": "demo-mix-genre", "kind": "genre-top", "title": english ? "Top singer-songwriters" : "Top cantautori",
            "subtitle": english ? "Your most played in the genre" : "I tuoi più ascoltati del genere",
            "description": english ? "The singer-songwriter tracks you play most, from the top down." : "I brani di cantautorato che ascolti di più, dal primo in giù.",
            "status": "ok", "trackCount": 4, "coverTrackIds": ["demo-t-34", "demo-t-33", "demo-t-2"],
        ]
        let weekly: [String: Any] = [
            "id": "demo-mix-weekly", "kind": "weekly", "title": english ? "Your week" : "La tua settimana",
            "subtitle": english ? "New every Monday" : "Nuovo ogni lunedì",
            "description": english ? "A tour of artists like the ones you played this week." : "Un giro tra artisti simili a quelli che hai ascoltato questa settimana.",
            "mood": "energy", "status": "ok", "trackCount": 4, "coverTrackIds": ["demo-t-25", "demo-t-19", "demo-t-28"],
        ]
        let again: [String: Any] = [
            "id": "demo-mix-rediscover", "kind": "rediscover", "title": english ? "Rediscover" : "Riscopri",
            "subtitle": english ? "Loved once, not heard for months" : "Li amavi, non li senti da mesi",
            "description": english ? "Songs you played a lot and then left behind." : "Brani che hai ascoltato tanto e poi lasciato lì.",
            "status": "ok", "trackCount": rediscover.count, "coverTrackIds": ["demo-t-33", "demo-t-2", "demo-t-20"],
        ]
        let dailyTracks = forYou + [
            ["trackId": "demo-t-3", "name": "Stanze vuote", "artist": "Le Persiane", "because": ["kind": "rediscover", "months": 4]],
            ["trackId": "demo-t-28", "name": "Metà e metà", "artist": "Ottavio Riva", "because": ["kind": "similar", "artist": "Le Persiane"]],
        ]
        return [
            (daily, dailyTracks),
            (genre, [forYou[3], rediscover[0], rediscover[1], forYou[1]]),
            (weekly, [forYou[4], forYou[5], rediscover[2], forYou[2]]),
            (again, rediscover),
        ]
    }

    static var rediscover: [[String: Any]] {
        [
            ["trackId": "demo-t-33", "name": "Tram numero nove", "artist": "Gino Ferla", "because": ["kind": "rediscover", "months": 5]],
            ["trackId": "demo-t-2", "name": "Lettera al sindaco", "artist": "Le Persiane", "because": ["kind": "rediscover", "months": 14]],
            ["trackId": "demo-t-28", "name": "Metà e metà", "artist": "Ottavio Riva", "because": ["kind": "rediscover", "months": 4]],
            ["trackId": "demo-t-20", "name": "Fili d'erba", "artist": "Vento Basso", "because": ["kind": "rediscover", "months": 3]],
        ]
    }

    static var libraryHealth: [String: Any] {
        [
            "tracks": 4_812, "linked": ["recording": 4_130, "artist": 4_402, "releaseGroup": 4_215],
            "artists": ["total": 286, "profiled": 241],
            "unlinkedAlbums": [["album": "Registrazioni di casa", "albumArtist": "Mattia", "tracks": 7]],
            "indexedAt": iso(-7_200), "indexing": false,
        ]
    }

    static var checkup: [String: Any] {
        [
            "duplicates": [
                [
                    "artist": "Le Persiane", "title": "Stanze vuote", "reason": "musicbrainz",
                    "copies": [
                        ["id": "Le Persiane/Stanze vuote (1986)", "name": "Stanze vuote", "artist": "Le Persiane",
                         "albumId": "demo-al-smiths", "tracks": 10, "formats": ["FLAC"], "sizeBytes": 298_000_000,
                         "recommended": true, "canMove": true],
                        ["id": "Le Persiane/Stanze vuote (2017 Remaster)", "name": "Stanze vuote (2017 Remaster)",
                         "artist": "Le Persiane", "tracks": 10, "formats": ["MP3"], "sizeBytes": 98_000_000,
                         "recommended": false, "addedByJade": ["requestId": 12, "at": iso(-1_200_000)], "canMove": true],
                    ],
                ],
                [
                    "artist": "Tuono Gentile", "title": "Cella 12", "reason": "name",
                    "copies": [
                        ["id": "Tuono Gentile/Cella 12 (2017)", "name": "Cella 12", "artist": "Tuono Gentile",
                         "albumId": "demo-al-caparezza", "tracks": 16, "formats": ["FLAC"], "sizeBytes": 412_000_000,
                         "recommended": true, "canMove": true],
                        ["id": "Tuono Gentile/Cella 12", "name": "Cella 12", "artist": "Tuono Gentile", "tracks": 14,
                         "formats": ["MP3"], "sizeBytes": 121_000_000, "recommended": false, "canMove": true],
                    ],
                ],
            ],
            "damaged": [
                ["kind": "incomplete", "requestId": 31, "artist": "Ottavio Riva",
                 "title": "Vol. 3 – In taxi fino al mare", "expected": 11, "found": 9],
            ],
            "stuck": [] as [Any],
            "pathsKnown": true, "indexedAt": iso(-7_200), "indexing": false, "trashDays": 30,
        ]
    }
}
