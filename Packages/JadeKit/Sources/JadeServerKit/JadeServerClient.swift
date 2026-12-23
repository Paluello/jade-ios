import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import JellyfinKit

public enum JadeServerError: Error, Equatable, Sendable {
    case invalidAddress
    /// Nothing answers at that address.
    case unreachable
    /// The same, for a server paired through iroh: it has no address to check and any network will do.
    case pairedUnreachable
    /// Something answers, but it is not a Jade-Server.
    case notJadeServer
    /// The saved access is no longer valid: connect again.
    case unauthorized
    case api(code: String, message: String)
    /// The album is already in the library (`409 already_in_library`): nothing was requested.
    case alreadyInLibrary(OwnedAlbum)
    case decoding
}

/// A saved connection to Jade-Server, kept in the Keychain.
public struct JadeServerLink: Codable, Sendable, Equatable {
    public let baseURL: URL
    public let token: String
    public let user: ServerUser

    public init(baseURL: URL, token: String, user: ServerUser) {
        self.baseURL = baseURL
        self.token = token
        self.user = user
    }
}

/// Client for the Jade-Server API (`/api/v1`).
public struct JadeServerClient: Sendable {
    public static let defaultPort = 8484

    public let baseURL: URL
    public let token: String?
    let transport: HTTPTransport
    let timeout: TimeInterval
    /// Called when nothing answers at `baseURL`: puts the way to the server back in order and returns the
    /// address to try once more (a new one if it changed), or nil when there is no way.
    let recover: (@Sendable () async -> URL?)?

    public init(baseURL: URL, token: String? = nil, transport: HTTPTransport, timeout: TimeInterval = 45,
                recover: (@Sendable () async -> URL?)? = nil) {
        self.baseURL = baseURL
        self.token = token
        self.transport = transport
        self.timeout = timeout
        self.recover = recover
    }

    public init(link: JadeServerLink, transport: HTTPTransport) {
        self.init(baseURL: link.baseURL, token: link.token, transport: transport)
    }

    // MARK: - Finding the server

    /// Where Jade-Server probably is: the same machine as Jellyfin, port 8484.
    public static func guesses(nearJellyfin jellyfinURL: URL) -> [URL] {
        guard let host = jellyfinURL.host(), !host.isEmpty else { return [] }
        var urls: [URL] = []
        for scheme in ["http", "https"] {
            var components = URLComponents()
            components.scheme = scheme
            components.host = host
            components.port = defaultPort
            if let url = components.url { urls.append(url) }
        }
        return urls
    }

    /// Base URLs to try for what the person typed. Without a port, 8484 is tried after the plain address.
    public static func candidates(from input: String) throws -> [URL] {
        let parsed: [URL]
        do {
            parsed = try ServerAddress.candidates(from: input)
        } catch {
            throw JadeServerError.invalidAddress
        }
        var result: [URL] = []
        for url in parsed {
            if url.port == nil, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.port = defaultPort
                if let withPort = components.url { result.append(withPort) }
            }
            result.append(url)
        }
        // Without a scheme ServerAddress puts https first; at home Jade-Server is usually plain http.
        return result.filter { $0.scheme == "http" } + result.filter { $0.scheme != "http" }
    }

    /// The first address that answers as a Jade-Server, with its health.
    public static func find(among urls: [URL], transport: HTTPTransport, timeout: TimeInterval = 3) async -> (URL, ServerHealth)? {
        for url in urls {
            let client = JadeServerClient(baseURL: url, transport: transport, timeout: timeout)
            if let health = try? await client.health() { return (url, health) }
        }
        return nil
    }

    // MARK: - Requests

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        let base = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        guard var components = URLComponents(string: base + "/api/v1/" + path) else { throw JadeServerError.invalidAddress }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw JadeServerError.invalidAddress }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            guard !Self.isCancellation(error), Self.canRepeat(request, after: error),
                  let recover, let url = await recover(), !Task.isCancelled else { throw JadeServerError.unreachable }
            do {
                (data, response) = try await transport.send(Self.moved(request, to: url))
            } catch {
                throw JadeServerError.unreachable
            }
        }
        switch response.statusCode {
        case 200..<300:
            return data
        default:
            if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
                if response.statusCode == 401, ["invalid_token", "not_signed_in"].contains(body.error.code) {
                    throw JadeServerError.unauthorized
                }
                if body.error.code == "already_in_library", let album = body.error.album {
                    throw JadeServerError.alreadyInLibrary(album)
                }
                throw JadeServerError.api(code: body.error.code, message: body.error.message)
            }
            throw response.statusCode == 401 ? JadeServerError.unauthorized : JadeServerError.notJadeServer
        }
    }

    /// A read can always be asked again. Anything else only if it never left the phone, so that an
    /// album is not requested twice when just the answer was lost.
    static func canRepeat(_ request: URLRequest, after error: Error) -> Bool {
        if request.httpMethod == "GET" { return true }
        return [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet].contains((error as? URLError)?.code)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// The same request at another address of the same server (only scheme, host and port change).
    static func moved(_ request: URLRequest, to base: URL) -> URLRequest {
        guard let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return request }
        components.scheme = base.scheme
        components.host = base.host()
        components.port = base.port
        var request = request
        request.url = components.url ?? url
        return request
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try decode(try await send(try request("GET", path, query: query)))
    }

    func post<T: Decodable>(_ path: String, json: [String: Any]? = nil) async throws -> T {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        return try decode(try await send(try request("POST", path, body: body ?? Data("{}".utf8))))
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw JadeServerError.decoding
        }
    }

    // MARK: - API

    public func health() async throws -> ServerHealth {
        let health: ServerHealth
        do {
            health = try await get("health")
        } catch JadeServerError.decoding {
            throw JadeServerError.notJadeServer
        }
        guard health.name == "Jade-Server" else { throw JadeServerError.notJadeServer }
        return health
    }

    /// Signs in with the Jellyfin session the app already has: no password to type.
    public func signIn(jellyfinToken: String) async throws -> JadeServerLink {
        let response: LoginResponse = try await post("auth/jellyfin", json: ["token": jellyfinToken])
        return JadeServerLink(baseURL: baseURL, token: response.token, user: response.user)
    }

    public func searchAlbums(_ query: String) async throws -> [CatalogAlbum] {
        let response: SearchAlbumsResponse = try await get("catalog/search", query: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: "album"),
        ])
        return response.albums
    }

    public func searchArtists(_ query: String) async throws -> [CatalogArtist] {
        let response: SearchArtistsResponse = try await get("catalog/search", query: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: "artist"),
        ])
        return response.artists
    }

    public func searchSongs(_ query: String) async throws -> [CatalogSong] {
        let response: SearchTracksResponse = try await get("catalog/search", query: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: "track"),
        ])
        return response.tracks
    }

    public func artist(id: String) async throws -> CatalogArtistDetail {
        try await get("catalog/artists/\(id)")
    }

    public func album(id: String) async throws -> CatalogAlbumDetail {
        try await get("catalog/albums/\(id)")
    }

    /// Asks for an album. Throws `.alreadyInLibrary` when the server finds it in the library, unless `force`.
    public func requestAlbum(releaseGroupId: String, releaseId: String?, force: Bool = false) async throws -> CreateRequestResponse {
        var body: [String: Any] = ["releaseGroupId": releaseGroupId]
        if let releaseId { body["releaseId"] = releaseId }
        if force { body["force"] = true }
        return try await post("requests", json: body)
    }

    public func requests() async throws -> [AlbumRequest] {
        let list: RequestList = try await get("requests")
        return list.requests
    }

    public func request(id: Int) async throws -> AlbumRequest {
        try await get("requests/\(id)")
    }

    /// Whether Soulseek, Jellyfin and the disk work. Older servers (before 1.3) answer 404.
    public func status() async throws -> ServerStatus {
        try await get("status")
    }

    /// How to reach this server from outside home (server 1.5 and later; older ones answer 404).
    public func bridge() async throws -> BridgeInfo {
        try await get("bridge")
    }

    public func summary() async throws -> RequestSummary {
        try await get("requests/summary")
    }

    public func approve(id: Int) async throws -> AlbumRequest {
        try await post("requests/\(id)/approve")
    }

    public func reject(id: Int, reason: String?, tryAnother: Bool) async throws -> AlbumRequest {
        var body: [String: Any] = ["tryAnother": tryAnother]
        if let reason, !reason.isEmpty { body["reason"] = reason }
        return try await post("requests/\(id)/reject", json: body)
    }

    public func pick(id: Int, candidateId: Int) async throws -> AlbumRequest {
        try await post("requests/\(id)/pick", json: ["candidateId": candidateId])
    }

    public func retry(id: Int) async throws -> AlbumRequest {
        try await post("requests/\(id)/retry")
    }

    /// Sends finished plays (`POST /plays`, at most 1,000 at a time). The server ignores ones it already has,
    /// so sending the same play twice after a lost answer is harmless.
    @discardableResult
    public func sendPlays(_ plays: [PlayUpload]) async throws -> Int {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(plays)
        let response: PlaysAccepted = try decode(try await send(try request("POST", "plays", body: body)))
        return response.accepted
    }

    // MARK: - Suggestions

    public func forYou(limit: Int = 50) async throws -> SuggestionList {
        try await get("suggestions/for-you", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public func rediscover(limit: Int = 30) async throws -> SuggestionList {
        try await get("suggestions/rediscover", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    /// The mixes made for the person (`GET /mixes`), today's first. Servers older than 1.6 answer 404:
    /// the app then builds its own from the suggestions and the library. The time zone tells morning from evening.
    public func mixes(language: String = "it", timeZone: TimeZone = .current) async throws -> [MixSummary] {
        let list: MixList = try await get("mixes", query: Self.mixQuery(language: language, timeZone: timeZone))
        return list.mixes
    }

    public func mix(id: String, language: String = "it", timeZone: TimeZone = .current) async throws -> MixDetail {
        try await get("mixes/\(Self.pathSafe(id))", query: Self.mixQuery(language: language, timeZone: timeZone))
    }

    /// "Altri brani": the mix made again with other songs (same id). Some mixes come back as they were.
    public func refreshMix(id: String, language: String = "it", timeZone: TimeZone = .current) async throws -> MixDetail {
        let call = try request("POST", "mixes/\(Self.pathSafe(id))/refresh", query: Self.mixQuery(language: language, timeZone: timeZone),
                               body: Data("{}".utf8))
        return try decode(try await send(call))
    }

    public func mixOptions(language: String = "it") async throws -> MixOptions {
        try await get("mixes/options", query: [URLQueryItem(name: "lang", value: language)])
    }

    /// "Crea un mix": a new mix (kind `custom`, kept 7 days). 409 `learning` and 404 `nothing_found` come as `.api`.
    public func createMix(mood: String?, seed: MixSeed?, minutes: Int, language: String = "it", timeZone: TimeZone = .current) async throws -> MixDetail {
        var json: [String: Any] = ["minutes": minutes]
        if let mood { json["mood"] = mood }
        if let seed { json["seed"] = seed.json }
        let body = try JSONSerialization.data(withJSONObject: json)
        let call = try request("POST", "mixes", query: Self.mixQuery(language: language, timeZone: timeZone), body: body)
        return try decode(try await send(call))
    }

    public func deleteMix(id: String) async throws {
        _ = try await send(try request("DELETE", "mixes/\(Self.pathSafe(id))"))
    }

    static func mixQuery(language: String, timeZone: TimeZone) -> [URLQueryItem] {
        [URLQueryItem(name: "lang", value: language), URLQueryItem(name: "tz", value: timeZone.identifier),
         URLQueryItem(name: "tzOffset", value: String(timeZone.secondsFromGMT() / 60))]
    }

    static func pathSafe(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? id
    }

    /// A radio from a song, an album or an artist (by name); give one of them.
    public func radio(trackId: String? = nil, albumId: String? = nil, artist: String? = nil, limit: Int = 50) async throws -> SuggestionList {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let trackId { query.append(URLQueryItem(name: "trackId", value: trackId)) }
        if let albumId { query.append(URLQueryItem(name: "albumId", value: albumId)) }
        if let artist { query.append(URLQueryItem(name: "artist", value: artist)) }
        return try await get("suggestions/radio", query: query)
    }

    /// `kind` is "track", "album" or "artist"; `key` is the song or album id, or the artist's name.
    public func hide(kind: String, key: String, label: String) async throws {
        let _: [String: Bool] = try await post("suggestions/hidden", json: ["kind": kind, "key": key, "label": label])
    }

    public func unhide(kind: String, key: String) async throws {
        let call = try self.request("DELETE", "suggestions/hidden", query: [
            URLQueryItem(name: "kind", value: kind), URLQueryItem(name: "key", value: key),
        ])
        _ = try await send(call)
    }

    public func hidden() async throws -> [HiddenSuggestion] {
        let list: HiddenList = try await get("suggestions/hidden")
        return list.items
    }

    public func libraryHealth() async throws -> LibraryHealth {
        try await get("library/health")
    }

    /// Starts reading the library again now (administrators only).
    public func indexLibrary() async throws {
        let _: [String: Bool] = try await post("library/index")
    }

    // MARK: - Library checkup (administrators)

    public func libraryCheckup() async throws -> LibraryCheckup {
        try await get("library/checkup")
    }

    /// Moves the chosen copies (their `id`) into the server's trash. The person has confirmed it in the app.
    public func moveToTrash(folders: [String]) async throws -> [MovedCopy] {
        let response: MovedCopies = try await post("library/checkup/move-to-trash", json: ["folders": folders, "confirm": true])
        return response.moved
    }

    public func trash() async throws -> [TrashItem] {
        let list: TrashList = try await get("library/trash")
        return list.items
    }

    public func restore(_ item: TrashItem) async throws {
        let _: [String: String] = try await post("library/trash/restore", json: ["batch": item.batch, "folder": item.folder])
    }

    public func playsSummary() async throws -> PlaysSummary {
        try await get("plays/summary")
    }

    // MARK: - Lyrics (server 1.4 and later; older servers answer 404)

    public func lyricsReport(trackId: String) async throws -> LyricsReport {
        try await get("lyrics/tracks/\(trackId)")
    }

    /// Songs whose lyrics the server changed after `since` (the `until` of the previous answer; nil the first time).
    public func lyricsChanges(since: String?) async throws -> LyricsChanges {
        try await get("lyrics/changes", query: since.map { [URLQueryItem(name: "since", value: $0)] } ?? [])
    }

    /// Tells the server, without the person doing anything, that a song's lyrics were opened and closed at once.
    @discardableResult
    public func sendLyricsSignal(trackId: String, kind: String = "closed_quickly") async throws -> Bool {
        let response: SignalRecorded = try await post("lyrics/signals", json: ["trackId": trackId, "kind": kind])
        return response.recorded
    }

    public func cancel(id: Int) async throws -> AlbumRequest {
        try decode(try await send(try request("DELETE", "requests/\(id)")))
    }
}
