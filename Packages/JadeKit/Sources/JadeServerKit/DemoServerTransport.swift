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
            return (200, ["awaitingApproval": 1, "needsPick": 0, "active": 2, "failed": 0])
        case ("GET", "suggestions/for-you"): return (200, ["status": "ok", "tracks": forYou])
        case ("GET", "suggestions/rediscover"): return (200, ["status": "ok", "tracks": rediscover])
        case ("GET", "suggestions/radio"): return (200, ["status": "ok", "tracks": forYou + rediscover])
        case ("GET", "suggestions/hidden"): return (200, ["items": [["kind": "artist", "key": "Enzo Jannacci", "label": "Enzo Jannacci"]]])
        case ("GET", "library/health"): return (200, libraryHealth)
        case ("GET", "library/checkup"): return (200, checkup)
        case ("GET", "library/trash"): return (200, ["items": [] as [Any]])
        case ("GET", "plays/summary"):
            return (200, ["total": 1284, "counted": 1131, "skipped": 153, "countedLast24h": 37, "lastPlayedAt": iso(-600)])
        case ("POST", "plays"): return (200, ["accepted": 0])
        case ("POST", "library/index"), ("POST", "suggestions/hidden"): return (200, ["ok": true])
        default:
            break
        }
        if method == "GET", path.hasPrefix("catalog/albums/") {
            let id = String(path.dropFirst("catalog/albums/".count))
            return (200, albumDetail(id: id))
        }
        if method == "GET", path.hasPrefix("catalog/artists/") {
            return (200, ["id": "demo-mb-bigthief", "name": "Big Thief", "albums": albums])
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
            "name": "Jade-Server", "version": "1.2.1", "jellyfin": "ok", "slskd": "disabled",
            "sources": [["id": "import", "name": "Cartella di importazione", "ok": true]],
        ]
    }

    static var artists: [[String: Any]] {
        [
            ["id": "demo-mb-bigthief", "name": "Big Thief", "disambiguation": "Band indie folk di Brooklyn", "country": "US"],
        ]
    }

    static func album(_ id: String, _ title: String, _ year: Int, inLibrary: Bool = false,
                      requestId: Int? = nil, requestState: String? = nil, type: String = "Album") -> [String: Any] {
        var value: [String: Any] = ["id": id, "title": title, "artist": "Big Thief", "artistId": "demo-mb-bigthief",
                                    "year": year, "type": type, "inLibrary": inLibrary]
        if let requestId { value["requestId"] = requestId }
        if let requestState { value["requestState"] = requestState }
        return value
    }

    static var albums: [[String: Any]] {
        [
            album("demo-rg-dragon", "Dragon New Warm Mountain I Believe in You", 2022, inLibrary: true),
            album("demo-rg-capacity", "Capacity", 2017, requestId: 41, requestState: "awaiting_approval"),
            album("demo-rg-twohands", "Two Hands", 2019),
            album("demo-rg-ufof", "U.F.O.F.", 2019),
            album("demo-rg-masterpiece", "Masterpiece", 2016),
        ]
    }

    static var songs: [[String: Any]] {
        [
            ["id": "demo-rec-1", "title": "Not", "artist": "Big Thief", "lengthMs": 366_000, "album": albums[2]],
            ["id": "demo-rec-2", "title": "Paul", "artist": "Big Thief", "lengthMs": 255_000, "album": albums[4]],
            ["id": "demo-rec-3", "title": "Cattails", "artist": "Big Thief", "lengthMs": 214_000, "album": albums[3]],
        ]
    }

    static let capacityTracks = ["Pretty Things", "Shark Smile", "Capacity", "Watering", "Coma", "Great White Shark",
                                 "Mythological Beauty", "Objects", "Haley", "Mary", "Black Diamonds"]

    static func tracks(_ titles: [String]) -> [[String: Any]] {
        titles.enumerated().map { index, title in
            ["disc": 1, "position": index + 1, "title": title, "lengthMs": 160_000 + (index * 37_000) % 140_000]
        }
    }

    static func albumDetail(id: String) -> [String: Any] {
        let summary = albums.first { $0["id"] as? String == id } ?? albums[2]
        let titles = id == "demo-rg-capacity" ? capacityTracks : (1...10).map { "Brano \($0)" }
        var detail: [String: Any] = [
            "id": summary["id"] ?? id, "title": summary["title"] ?? "", "artist": "Big Thief", "year": summary["year"] ?? 2019,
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
            "folder": "Big Thief - Capacity (2017) [FLAC]", "format": "flac", "trackCount": 11,
            "sizeBytes": 312_000_000, "score": 0.97, "autoOk": true, "status": "picked",
        ]
    }

    static var requests: [[String: Any]] {
        let me: [String: Any] = ["id": "demo", "name": "mattia"]
        return [
            [
                "id": 41, "user": me, "state": "awaiting_approval", "releaseGroupId": "demo-rg-capacity",
                "releaseId": "demo-rg-capacity-ed", "artist": "Big Thief", "title": "Capacity", "year": 2017,
                "trackCount": 11, "createdAt": iso(-3_000), "updatedAt": iso(-1_200), "finishedAt": iso(-1_200),
                "checks": ["tracksMatch": true, "durationsOk": true, "tagged": true, "cover": true, "jellyfinRefreshed": true],
                "source": importSource, "tracks": tracks(capacityTracks),
            ],
            [
                "id": 42, "user": me, "state": "downloading", "releaseGroupId": "demo-rg-exuvia",
                "releaseId": "demo-rg-exuvia-ed", "artist": "Caparezza", "title": "Exuvia", "year": 2021,
                "trackCount": 13, "progress": 0.62, "stepDetail": "8 brani su 13", "createdAt": iso(-900), "updatedAt": iso(-20),
            ],
            [
                "id": 43, "user": ["id": "demo-2", "name": "Giulia"], "state": "queued", "releaseGroupId": "demo-rg-dalla",
                "releaseId": "demo-rg-dalla-ed", "artist": "Lucio Dalla", "title": "Lucio Dalla", "year": 1979,
                "trackCount": 9, "createdAt": iso(-300), "updatedAt": iso(-300),
            ],
            [
                "id": 39, "user": me, "state": "approved", "releaseGroupId": "demo-rg-strangeways",
                "releaseId": "demo-rg-strangeways-ed", "artist": "The Smiths", "title": "Strangeways, Here We Come",
                "year": 1987, "trackCount": 10, "createdAt": iso(-90_000), "updatedAt": iso(-80_000), "finishedAt": iso(-80_000),
            ],
            [
                "id": 37, "user": me, "state": "approved", "releaseGroupId": "demo-rg-alba",
                "releaseId": "demo-rg-alba-ed", "artist": "Brunori Sas", "title": "A casa tutto bene",
                "year": 2017, "trackCount": 11, "createdAt": iso(-260_000), "updatedAt": iso(-250_000), "finishedAt": iso(-250_000),
            ],
        ]
    }

    // Song ids of the demo library (`seedDemoLibrary`): Smiths 1–10, Yellow House 11–14, Big Thief 15–22,
    // Caparezza 23–27, Brunori Sas 28–32, Jannacci 33–36.
    static var forYou: [[String: Any]] {
        [
            ["trackId": "demo-t-9", "name": "There Is a Light That Never Goes Out", "artist": "The Smiths", "because": ["kind": "favorite"]],
            ["trackId": "demo-t-30", "name": "Mio fratello Alessandro", "artist": "Brunori Sas",
             "because": ["kind": "similar", "artist": "Caparezza"]],
            ["trackId": "demo-t-16", "name": "Time Escaping", "artist": "Big Thief", "because": ["kind": "top", "artist": "Big Thief"]],
            ["trackId": "demo-t-34", "name": "Ho visto un re", "artist": "Enzo Jannacci", "because": ["kind": "genre", "tag": "cantautorato"]],
            ["trackId": "demo-t-25", "name": "La caduta di Atlante", "artist": "Caparezza", "because": ["kind": "top", "artist": "Caparezza"]],
            ["trackId": "demo-t-19", "name": "Dragon New Warm Mountain I Believe in You", "artist": "Big Thief",
             "because": ["kind": "tags", "artist": "Yellow House", "tag": "indie folk"]],
        ]
    }

    static var rediscover: [[String: Any]] {
        [
            ["trackId": "demo-t-33", "name": "Vengo anch'io. No, tu no", "artist": "Enzo Jannacci", "because": ["kind": "rediscover", "months": 5]],
            ["trackId": "demo-t-2", "name": "Frankly, Mr. Shankly", "artist": "The Smiths", "because": ["kind": "rediscover", "months": 14]],
            ["trackId": "demo-t-28", "name": "Il mondo si divide", "artist": "Brunori Sas", "because": ["kind": "rediscover", "months": 4]],
            ["trackId": "demo-t-20", "name": "Sparrow", "artist": "Big Thief", "because": ["kind": "rediscover", "months": 3]],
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
                    "artist": "The Smiths", "title": "The Queen Is Dead", "reason": "musicbrainz",
                    "copies": [
                        ["id": "The Smiths/The Queen Is Dead (1986)", "name": "The Queen Is Dead", "artist": "The Smiths",
                         "albumId": "demo-al-smiths", "tracks": 10, "formats": ["FLAC"], "sizeBytes": 298_000_000,
                         "recommended": true, "canMove": true],
                        ["id": "The Smiths/The Queen Is Dead (2017 Remaster)", "name": "The Queen Is Dead (2017 Remaster)",
                         "artist": "The Smiths", "tracks": 10, "formats": ["MP3"], "sizeBytes": 98_000_000,
                         "recommended": false, "addedByJade": ["requestId": 12, "at": iso(-1_200_000)], "canMove": true],
                    ],
                ],
                [
                    "artist": "Caparezza", "title": "Prisoner 709", "reason": "name",
                    "copies": [
                        ["id": "Caparezza/Prisoner 709 (2017)", "name": "Prisoner 709", "artist": "Caparezza",
                         "albumId": "demo-al-caparezza", "tracks": 16, "formats": ["FLAC"], "sizeBytes": 412_000_000,
                         "recommended": true, "canMove": true],
                        ["id": "Caparezza/Prisoner 709", "name": "Prisoner 709", "artist": "Caparezza", "tracks": 14,
                         "formats": ["MP3"], "sizeBytes": 121_000_000, "recommended": false, "canMove": true],
                    ],
                ],
            ],
            "damaged": [
                ["kind": "incomplete", "requestId": 31, "artist": "Brunori Sas",
                 "title": "Vol. 3 – Il cammino di Santiago in taxi", "expected": 11, "found": 9],
            ],
            "stuck": [] as [Any],
            "pathsKnown": true, "indexedAt": iso(-7_200), "indexing": false, "trashDays": 30,
        ]
    }
}
