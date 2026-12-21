import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Who is calling: sent to Jellyfin in every `Authorization` header.
public struct ClientIdentity: Sendable, Equatable {
    public let deviceName: String
    public let deviceId: String
    public let appVersion: String

    public init(deviceName: String, deviceId: String, appVersion: String) {
        self.deviceName = deviceName
        self.deviceId = deviceId
        self.appVersion = appVersion
    }
}

public struct PublicServerInfo: Decodable, Sendable, Equatable {
    public let serverName: String
    public let version: String
    public let id: String
    /// The address Jellyfin thinks it has on its own network. Can be an inner Docker address: check it answers.
    public let localAddress: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case id = "Id"
        case localAddress = "LocalAddress"
    }
}

public actor JellyfinClient {
    public static let minimumVersion = [10, 10, 0]

    public let baseURL: URL
    public let identity: ClientIdentity
    let transport: HTTPTransport
    let token: String?

    public init(baseURL: URL, identity: ClientIdentity, transport: HTTPTransport, token: String? = nil) {
        self.baseURL = baseURL
        self.identity = identity
        self.transport = transport
        self.token = token
    }

    /// Finds the first address that answers as a Jellyfin server and checks its version.
    public static func connect(input: String, identity: ClientIdentity, transport: HTTPTransport) async throws -> (JellyfinClient, PublicServerInfo) {
        for candidate in try ServerAddress.candidates(from: input) {
            let client = JellyfinClient(baseURL: candidate, identity: identity, transport: transport)
            let info: PublicServerInfo
            do {
                // Short timeout: a plain-http server (e.g. on Tailscale) must not keep the https attempt waiting.
                info = try await client.publicInfo(timeout: 5)
            } catch {
                continue
            }
            guard isSupported(version: info.version) else { throw JellyfinError.unsupportedVersion(info.version) }
            return (client, info)
        }
        throw JellyfinError.serverUnreachable
    }

    public static func isSupported(version: String) -> Bool {
        let parts = version.split(separator: ".").map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return false }
        let numbers = parts.compactMap { $0 }
        for i in 0..<minimumVersion.count {
            let have = i < numbers.count ? numbers[i] : 0
            if have != minimumVersion[i] { return have > minimumVersion[i] }
        }
        return true
    }

    public func publicInfo(timeout: TimeInterval = 15) async throws -> PublicServerInfo {
        try await get("System/Info/Public", timeout: timeout)
    }

    // MARK: - Request plumbing

    var authorizationHeader: String {
        func quoted(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "'") }
        var header = #"MediaBrowser Client="Jade", Device="\#(quoted(identity.deviceName))", DeviceId="\#(quoted(identity.deviceId))", Version="\#(quoted(identity.appVersion))""#
        if let token { header += #", Token="\#(token)""# }
        return header
    }

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var url = baseURL.appendingPathComponent(path)
        if !query.isEmpty {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.queryItems = query
            url = components.url!
        }
        return url
    }

    func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil, timeout: TimeInterval = 15) -> URLRequest {
        var request = URLRequest(url: url(path, query: query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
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
        } catch let error as JellyfinError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw JellyfinError.timedOut
            default: throw JellyfinError.serverUnreachable
            }
        } catch {
            throw JellyfinError.serverUnreachable
        }
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw JellyfinError.invalidCredentials
        default: throw JellyfinError.http(response.statusCode)
        }
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 15) async throws -> T {
        try decode(try await send(request("GET", path, query: query, timeout: timeout)))
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder.jellyfin.decode(T.self, from: data)
        } catch {
            throw JellyfinError.decoding
        }
    }
}

extension JSONDecoder {
    static var jellyfin: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            if let date = JellyfinDate.parse(string) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(string)"))
        }
        return decoder
    }
}

/// Jellyfin sends dates like `2024-05-01T10:20:30.1234567Z` (7 fractional digits).
public enum JellyfinDate {
    public static func parse(_ string: String) -> Date? {
        var s = string
        if let dot = s.firstIndex(of: "."), let end = s[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let fraction = s[s.index(after: dot)..<end].prefix(3)
            s = String(s[..<dot]) + "." + fraction.padding(toLength: 3, withPad: "0", startingAt: 0) + String(s[end...])
        }
        // Jellyfin sometimes omits the time zone (`0001-01-01T00:00:00`): read it as UTC.
        if !s.hasSuffix("Z"), s.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) == nil { s += "Z" }
        if let date = try? Date(s, strategy: withFraction) { return date }
        return try? Date(s, strategy: plain)
    }

    public static func format(_ date: Date) -> String {
        date.formatted(plain)
    }

    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plain = Date.ISO8601FormatStyle()
}
