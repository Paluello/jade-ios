import Foundation
import IrohLib
import Network
import JadeJam

/// A tiny web server on the guest's own phone (127.0.0.1 only): AVPlayer asks it for a song as it would
/// ask Jellyfin, with byte ranges, and the server fetches those bytes from the host through iroh.
/// Plain HTTP is what AVPlayer streams most reliably, FLAC included.
final class JamLocalServer: @unchecked Sendable {
    private let connection: Connection
    private let queue = DispatchQueue(label: "jade.jam.http")
    private var listener: NWListener?
    private(set) var port: UInt16?
    /// Tells the screen why a piece of the song didn't arrive.
    var onProblem: (@Sendable (String) -> Void)?

    init(connection: Connection) { self.connection = connection }

    /// Starts listening; returns once the port is known.
    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        parameters.acceptLocalOnly = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] client in self?.accept(client) }
        return try await withCheckedThrowingContinuation { continuation in
            let resumed = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if resumed.claim() { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error):
                    if resumed.claim() { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    func url(for track: JamTrack, port: UInt16) -> URL {
        let id = track.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? track.id
        return URL(string: "http://127.0.0.1:\(port)/audio/\(id).\(JamContentType.fileExtension(forContainer: track.container))")!
    }

    /// Containers by track id, so the answer says the right file type.
    private var containers: [String: String] = [:]
    func remember(_ track: JamTrack) { queue.async { self.containers[track.id] = track.container } }

    private func accept(_ client: NWConnection) {
        client.start(queue: queue)
        readHead(client, buffer: Data())
    }

    private func readHead(_ client: NWConnection, buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                Task { await self.answer(head, client: client) }
            } else if error != nil || complete || buffer.count > 64 * 1024 {
                client.cancel()
            } else {
                self.readHead(client, buffer: buffer)
            }
        }
    }

    private func answer(_ head: String, client: NWConnection) async {
        guard let request = JamHTTP.parse(head) else {
            await send(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), on: client)
            client.cancel()
            return
        }
        let container = queue.sync { containers[request.trackId] }
        let length: Int64? = request.rangeEnd.map { $0 - (request.rangeStart ?? 0) + 1 }
        do {
            let channel = JamChannel(try await connection.openBi())
            try await channel.write(JamOpening.media(JamStreamRequest(kind: .audio, id: request.trackId, offset: request.rangeStart ?? 0, length: length)))
            let reply = try await channel.next(JamStreamResponse.self)
            guard let reply, reply.ok, reply.totalLength > 0 else {
                onProblem?(String(localized: "Chi ospita non riesce a mandare il brano") + (reply?.message.map { ": \($0)" } ?? "."))
                await send(Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), on: client)
                client.cancel()
                return
            }
            let answer = JamHTTP.responseHead(for: request, total: reply.totalLength, mime: JamContentType.mime(forContainer: container))
            guard await send(Data(answer.head.utf8), on: client) else { await channel.stopReading(); client.cancel(); return }
            if request.method != "HEAD" {
                var left = answer.length
                while left > 0, let piece = try await channel.nextRaw() {
                    let chunk = piece.prefix(Int(min(Int64(piece.count), left)))
                    // AVPlayer hung up (a seek, the next song): stop asking the host.
                    guard await send(chunk, on: client) else { break }
                    left -= Int64(chunk.count)
                }
            }
            await channel.stopReading()
            client.cancel()
        } catch {
            onProblem?(String(localized: "Il brano si è interrotto: \(error.localizedDescription)"))
            client.cancel()
        }
    }

    @discardableResult
    private func send(_ data: Data, on client: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            client.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
}

/// Resumes a continuation only once, whatever calls first (also used by the bridge tunnel).
final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
