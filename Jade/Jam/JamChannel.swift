import Foundation
import IrohLib
import JadeJam

/// One iroh stream that carries framed JSON messages (see JamFrame), and after them, for a file,
/// plain bytes.
actor JamChannel {
    private let sendStream: SendStream
    private let recvStream: RecvStream
    private var buffer = Data()
    private static let chunk: UInt32 = 64 * 1024

    init(send: SendStream, recv: RecvStream) {
        sendStream = send
        recvStream = recv
    }

    init(_ stream: BiStream) { self.init(send: stream.send(), recv: stream.recv()) }

    func write<T: Encodable & Sendable>(_ value: T) async throws {
        try await sendStream.writeAll(buf: JamFrame.encode(value))
    }

    func writeRaw(_ data: Data) async throws {
        try await sendStream.writeAll(buf: data)
    }

    /// The next message, or nil when the other side closed the stream.
    func next<T: Decodable>(_ type: T.Type) async throws -> T? {
        while true {
            if let length = JamFrame.length(of: buffer) {
                guard length <= JamFrame.maxLength else { throw JamFrame.Failure.tooLarge(length) }
                if buffer.count >= 4 + length {
                    let start = buffer.startIndex + 4
                    let body = buffer.subdata(in: start..<(start + length))
                    buffer = Data(buffer[(start + length)...])
                    return try JSONDecoder().decode(T.self, from: body)
                }
            }
            let data = try await recvStream.read(sizeLimit: Self.chunk)
            if data.isEmpty { return nil }
            buffer.append(data)
        }
    }

    /// Plain bytes after the messages (a file), or nil at the end of the stream.
    func nextRaw() async throws -> Data? {
        if !buffer.isEmpty {
            defer { buffer = Data() }
            return buffer
        }
        let data = try await recvStream.read(sizeLimit: Self.chunk)
        return data.isEmpty ? nil : data
    }

    func finish() async { try? await sendStream.finish() }

    /// Tells the other side to stop sending (the guest's player no longer needs the rest of a file).
    func stopReading() async { try? await recvStream.stop(errorCode: 0) }
}

/// What host and guests share about iroh: how to open an endpoint.
enum JamNetwork {
    /// A relay of your own (Account › Ascolta insieme), for when n0's free public relays are not
    /// enough. Empty: n0's public relays, fine for friends ("development and hobby use").
    static let relayKey = "jade.jam.relay"
    /// The name guests see; Jellyfin's user name until changed.
    static let nameKey = "jade.jam.name"

    static var customRelay: String? {
        let value = UserDefaults.standard.string(forKey: relayKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    /// A new endpoint, with a new identity each time: an invite stops working once its room is closed.
    static func bind(accepting: Bool) async throws -> Endpoint {
        let relayMode = try customRelay.map { try RelayMode.customFromUrls(urls: [$0]) }
        return try await Endpoint.bind(options: EndpointOptions(
            preset: presetN0(),
            alpns: accepting ? [Jam.alpn] : nil,
            relayMode: relayMode
        ))
    }

    /// Waits until the endpoint has its home relay, so the invite says how to reach it from anywhere.
    /// Gives up after a few seconds (no network): the invite then works only on the same network.
    static func waitOnline(_ endpoint: Endpoint, seconds: Double = 8) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await endpoint.online() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await group.next()
            group.cancelAll()
        }
    }

    static func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
}
