import Foundation

/// What Jade keeps to reach Jade-Server and Jellyfin from outside home, through iroh (server 1.5 and later).
/// Read at home from `GET /api/v1/bridge` and saved on the phone; away from home the app dials `ticket`
/// and passes `token` in the first frame of each stream.
public struct BridgeInfo: Codable, Sendable, Equatable {
    public let status: String
    public let ticket: String?
    public let token: String
    public let alpn: String
    public let endpointId: String?

    public init(status: String, ticket: String?, token: String, alpn: String, endpointId: String?) {
        self.status = status
        self.ticket = ticket
        self.token = token
        self.alpn = alpn
        self.endpointId = endpointId
    }

    /// Usable from outside: the server was online when it gave its ticket.
    public var isUsable: Bool { ticket?.isEmpty == false }
}

/// The few rules of the bridge protocol, kept apart from iroh so they can be tested on Linux.
public enum JadeBridge {
    public static let alpn = Data("jade/bridge/1".utf8)

    /// What the stream leads to on the server's side.
    public enum Target: String, Sendable, CaseIterable {
        case jellyfin
        case server
    }

    struct Header: Codable { let token: String; let target: String }
    /// The server's first answer. `token` comes only when a phone is paired with a one-time code.
    public struct Reply: Codable, Sendable { public let ok: Bool; public let message: String?; public let token: String? }

    /// A pairing link from the server's /pair page: `jade://pair?t=<ticket>&c=<code>&n=<name>`.
    public struct PairInvite: Sendable, Equatable {
        public let ticket: String
        public let code: String
        public let name: String

        /// Reads the link from a QR or from pasted text (spaces and new lines around it are fine).
        public init?(_ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let components = URLComponents(string: trimmed), components.scheme == "jade", components.host == "pair" else { return nil }
            let items = components.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
            guard let ticket = value("t"), let code = value("c") else { return nil }
            self.ticket = ticket
            self.code = code
            self.name = value("n") ?? "Jade-Server"
        }
    }

    /// The first frame of a pairing stream: the one-time code in place of the token.
    public static func pairHeader(code: String) -> Data {
        frame(try! JSONEncoder().encode(Header(token: code, target: "pair")))
    }

    /// The first frame of a stream: 4 bytes of length (big endian), then JSON.
    public static func header(token: String, target: Target) -> Data {
        frame(try! JSONEncoder().encode(Header(token: token, target: target.rawValue)))
    }

    static func frame(_ body: Data) -> Data {
        var length = UInt32(body.count).bigEndian
        var data = Data(bytes: &length, count: 4)
        data.append(body)
        return data
    }

    /// The server's answer and any bytes that came after it in `buffer`; nil while it is incomplete.
    public static func reply(in buffer: Data) throws -> (Reply, Data)? {
        guard buffer.count >= 4 else { return nil }
        let bytes = [UInt8](buffer.prefix(4))
        let length = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard length <= 64 * 1024 else { throw JadeServerError.decoding }
        guard buffer.count >= 4 + length else { return nil }
        let start = buffer.startIndex + 4
        let reply = try JSONDecoder().decode(Reply.self, from: buffer.subdata(in: start..<(start + length)))
        return (reply, Data(buffer[(start + length)...]))
    }

    /// The same address as `url` (path included, e.g. a Jellyfin behind /jellyfin), on this phone's tunnel.
    public static func local(_ url: URL, port: UInt16) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.user = nil
        components.password = nil
        return components.url ?? URL(string: "http://127.0.0.1:\(port)")!
    }
}
