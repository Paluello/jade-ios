import Foundation

/// Messages travel as JSON, each one preceded by its length in 4 bytes (big-endian), so the receiver
/// knows where one ends even when the network splits or joins them.
public enum JamFrame {
    /// Larger than any real message (a state with a long queue is a few hundred KB at most).
    public static let maxLength = 4 << 20

    public enum Failure: Error, Equatable { case tooLarge(Int) }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let body = try JSONEncoder().encode(value)
        guard body.count <= maxLength else { throw Failure.tooLarge(body.count) }
        var length = UInt32(body.count).bigEndian
        var data = Data(bytes: &length, count: 4)
        data.append(body)
        return data
    }

    /// Length of the frame starting at the beginning of `data`, once its 4 bytes have arrived.
    public static func length(of header: Data) -> Int? {
        guard header.count >= 4 else { return nil }
        let bytes = [UInt8](header.prefix(4))
        return Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
    }
}

/// Collects bytes as they arrive and hands back whole messages.
public struct JamFrameReader<T: Decodable> {
    private var buffer = Data()

    public init() {}

    public mutating func push(_ data: Data) throws -> [T] {
        buffer.append(data)
        var out: [T] = []
        while let length = JamFrame.length(of: buffer) {
            guard length <= JamFrame.maxLength else { throw JamFrame.Failure.tooLarge(length) }
            guard buffer.count >= 4 + length else { break }
            let start = buffer.startIndex + 4
            let body = buffer.subdata(in: start..<(start + length))
            buffer = Data(buffer[(start + length)...])
            out.append(try JSONDecoder().decode(T.self, from: body))
        }
        return out
    }
}

/// Clock offset between a guest and the host, measured with pings like NTP: the guest notes when it
/// sent the ping and when the answer came back, the host writes its own time in the answer. The sample
/// with the shortest round trip is the most trustworthy.
public struct JamClock: Sendable {
    private struct Sample { var offsetMs: Double; var roundTripMs: Double }
    private var samples: [Sample] = []
    private let keep: Int

    public init(keep: Int = 8) { self.keep = keep }

    /// `sent` and `received` on the guest's clock; `host` on the host's.
    public mutating func add(sentMs: Int64, hostMs: Int64, receivedMs: Int64) {
        let roundTrip = Double(receivedMs - sentMs)
        guard roundTrip >= 0 else { return }
        let offset = Double(hostMs) - (Double(sentMs) + Double(receivedMs)) / 2
        samples.append(Sample(offsetMs: offset, roundTripMs: roundTrip))
        if samples.count > keep { samples.removeFirst(samples.count - keep) }
    }

    public var isReady: Bool { !samples.isEmpty }

    /// Host time minus guest time, in milliseconds.
    public var offsetMs: Double { samples.min { $0.roundTripMs < $1.roundTripMs }?.offsetMs ?? 0 }
    public var roundTripMs: Double? { samples.map(\.roundTripMs).min() }

    public func hostTime(fromGuestMs guest: Int64) -> Int64 { guest + Int64(offsetMs.rounded()) }
}

/// When a guest's player should jump to catch up with the host.
public enum JamSync {
    /// Small differences are not heard across two houses; jumping for them would make the music stutter.
    public static let tolerance: Double = 1.0

    public static func needsSeek(actual: Double, expected: Double, tolerance: Double = tolerance) -> Bool {
        abs(actual - expected) > tolerance
    }
}

/// The invite a host shares: a link that opens Jade on the guest's phone with the room's iroh ticket.
public enum JamInvite {
    public static let scheme = "jade"
    public static let host = "jam"

    public static func link(ticket: String, hostName: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: "t", value: ticket), URLQueryItem(name: "n", value: hostName)]
        return components.url!
    }

    public struct Parsed: Equatable, Sendable {
        public var ticket: String
        public var hostName: String?
    }

    /// Reads a link (jade://jam?t=…) or a bare ticket pasted as text.
    public static func parse(_ text: String) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let components = URLComponents(string: trimmed), components.scheme == scheme, components.host == host {
            let items = components.queryItems ?? []
            guard let ticket = items.first(where: { $0.name == "t" })?.value, !ticket.isEmpty else { return nil }
            return Parsed(ticket: ticket, hostName: items.first(where: { $0.name == "n" })?.value)
        }
        // iroh endpoint tickets start with "endpoint" and are letters and digits only.
        if trimmed.hasPrefix("endpoint"), trimmed.allSatisfy({ $0.isLetter || $0.isNumber }) {
            return Parsed(ticket: trimmed, hostName: nil)
        }
        return nil
    }
}

/// The file type AVFoundation needs to read a song that doesn't come from a URL with an extension.
public enum JamContentType {
    /// Jellyfin can name several containers at once ("mov,mp4,m4a,3gp,3g2,mj2" for an .m4a file).
    public static func uti(forContainer container: String?) -> String {
        let names = (container ?? "").lowercased().split(separator: ",").map(String.init)
        for name in names where uti(single: name) != "public.audio" { return uti(single: name) }
        return "public.audio"
    }

    private static func uti(single container: String) -> String {
        switch container {
        case "mp3": "public.mp3"
        case "flac": "org.xiph.flac"
        case "m4a", "mp4", "aac", "alac": "com.apple.m4a-audio"
        case "wav": "com.microsoft.waveform-audio"
        case "aiff", "aif": "public.aiff-audio"
        case "ogg", "opus": "org.xiph.ogg-audio"
        default: "public.audio"
        }
    }
}

/// The HTTP side of the guest's player: a request for part of a song on the phone's own little server.
public enum JamHTTP {
    public struct Request: Equatable, Sendable {
        public var method: String
        public var trackId: String
        /// From the Range header; nil when the whole file is asked for.
        public var rangeStart: Int64?
        public var rangeEnd: Int64?
    }

    /// Reads "GET /audio/<id>.<ext> HTTP/1.1" and a "Range: bytes=a-b" (or "a-") header.
    public static func parse(_ head: String) -> Request? {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2, parts[1].hasPrefix("/audio/") else { return nil }
        var name = String(parts[1].dropFirst("/audio/".count))
        if let dot = name.lastIndex(of: ".") { name = String(name[..<dot]) }
        guard !name.isEmpty, let trackId = name.removingPercentEncoding else { return nil }
        var request = Request(method: String(parts[0]), trackId: trackId)
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "range" else { continue }
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("bytes=") else { continue }
            let bounds = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            if bounds.count == 2 {
                request.rangeStart = Int64(bounds[0])
                request.rangeEnd = Int64(bounds[1])
            }
        }
        return request
    }

    /// The headers of the answer, once the host has said how big the file is.
    public static func responseHead(for request: Request, total: Int64, mime: String) -> (head: String, offset: Int64, length: Int64) {
        guard let start = request.rangeStart, start < total else {
            if request.rangeStart != nil {
                return ("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", 0, 0)
            }
            let head = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(total)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n"
            return (head, 0, total)
        }
        let end = min(request.rangeEnd ?? (total - 1), total - 1)
        let length = end - start + 1
        let head = "HTTP/1.1 206 Partial Content\r\nContent-Type: \(mime)\r\nContent-Length: \(length)\r\nContent-Range: bytes \(start)-\(end)/\(total)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n"
        return (head, start, length)
    }
}

extension JamContentType {
    public static func mime(forContainer container: String?) -> String {
        switch uti(forContainer: container) {
        case "public.mp3": "audio/mpeg"
        case "org.xiph.flac": "audio/flac"
        case "com.apple.m4a-audio": "audio/mp4"
        case "com.microsoft.waveform-audio": "audio/wav"
        case "public.aiff-audio": "audio/aiff"
        case "org.xiph.ogg-audio": "audio/ogg"
        default: "application/octet-stream"
        }
    }

    public static func fileExtension(forContainer container: String?) -> String {
        switch uti(forContainer: container) {
        case "public.mp3": "mp3"
        case "org.xiph.flac": "flac"
        case "com.apple.m4a-audio": "m4a"
        case "com.microsoft.waveform-audio": "wav"
        case "public.aiff-audio": "aiff"
        case "org.xiph.ogg-audio": "ogg"
        default: "audio"
        }
    }
}
