import Foundation
import IrohLib
import Network
import JadeServerKit
import JellyfinKit

/// Away from home: two tiny listeners on this phone (127.0.0.1 only), one for Jellyfin and one for
/// Jade-Server. Every connection the app opens to them travels inside an iroh stream to Jade-Server
/// at home, which passes it on (bridge protocol `jade/bridge/1`). Jellyfin itself stays closed to the internet.
final class BridgeTunnel: @unchecked Sendable {
    private let info: BridgeInfo
    private let link: BridgeLink
    private let queue = DispatchQueue(label: "jade.bridge")
    private var listeners: [NWListener] = []
    /// Tells the screen what went wrong with the last connection.
    var onProblem: (@Sendable (String) -> Void)?

    init(info: BridgeInfo) {
        self.info = info
        link = BridgeLink(info: info)
    }

    /// Dials Jade-Server, then opens the two listeners. Returns their ports.
    func start() async throws -> [JadeBridge.Target: UInt16] {
        _ = try await link.connection()
        var ports: [JadeBridge.Target: UInt16] = [:]
        for target in JadeBridge.Target.allCases {
            ports[target] = try await listen(for: target)
        }
        return ports
    }

    /// Whether Jade-Server really answers at the other end. iOS closes the listeners and the sockets of an
    /// app it suspends, and nothing says so when the app comes back: the only way to know is to ask.
    /// `server` is the local address that stands for Jade-Server.
    func answers(at server: URL) async -> Bool {
        let listening = queue.sync { !listeners.isEmpty && listeners.allSatisfy { $0.state == .ready } }
        guard listening else { return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return (try? await JadeServerClient(baseURL: server, transport: URLSessionTransport(session: session), timeout: 8).health()) != nil
    }

    func stop() async {
        queue.sync {
            listeners.forEach { $0.cancel() }
            listeners = []
        }
        await link.close()
    }

    /// Direct or through a relay, with the round trip, for Impostazioni › Connessione.
    func path() async -> BridgePath? { await link.path() }

    /// Pairs this phone with a code from the server's /pair page: returns the bridge token.
    static func pair(_ invite: JadeBridge.PairInvite) async throws -> String {
        let relayMode = try JamNetwork.customRelay.map { try RelayMode.customFromUrls(urls: [$0]) }
        let endpoint = try await Endpoint.bind(options: EndpointOptions(preset: presetN0(), alpns: nil, relayMode: relayMode))
        do {
            let token = try await exchange(invite, on: endpoint)
            try? await endpoint.close()
            return token
        } catch {
            try? await endpoint.close()
            throw error
        }
    }

    private static func exchange(_ invite: JadeBridge.PairInvite, on endpoint: Endpoint) async throws -> String {
        let ticket = try EndpointTicket.fromString(str: invite.ticket)
        let connection = try await endpoint.connect(addr: ticket.endpointAddr(), alpn: JadeBridge.alpn)
        let stream = try await connection.openBi()
        try await stream.send().writeAll(buf: JadeBridge.pairHeader(code: invite.code))
        let recv = stream.recv()
        var buffer = Data()
        while true {
            let data = try await recv.read(sizeLimit: 64 * 1024)
            if data.isEmpty { throw JadeServerError.unreachable }
            buffer.append(data)
            if let (reply, _) = try JadeBridge.reply(in: buffer) {
                guard reply.ok, let token = reply.token else {
                    throw JadeServerError.api(code: "pair_refused", message: reply.message ?? "")
                }
                return token
            }
        }
    }

    private func listen(for target: JadeBridge.Target) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        parameters.acceptLocalOnly = true
        let listener = try NWListener(using: parameters)
        queue.sync { listeners.append(listener) }
        listener.newConnectionHandler = { [weak self] client in
            guard let self else { client.cancel(); return }
            client.start(queue: self.queue)
            Task { await self.carry(client, to: target) }
        }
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

    /// One local connection, carried both ways through one iroh stream until either side closes.
    private func carry(_ client: NWConnection, to target: JadeBridge.Target) async {
        let stream: BiStream
        do {
            stream = try await link.openStream()
        } catch {
            onProblem?(String(localized: "Non raggiungo Jade-Server: \(error.localizedDescription)"))
            client.cancel()
            return
        }
        let send = stream.send()
        let recv = stream.recv()
        do {
            try await send.writeAll(buf: JadeBridge.header(token: info.token, target: target))
            var buffer = Data()
            var parsed: (JadeBridge.Reply, Data)?
            while parsed == nil {
                let data = try await recv.read(sizeLimit: 64 * 1024)
                if data.isEmpty { throw CancellationError() }
                buffer.append(data)
                parsed = try JadeBridge.reply(in: buffer)
            }
            guard let (reply, rest) = parsed, reply.ok else {
                onProblem?(parsed?.0.message ?? String(localized: "Jade-Server ha rifiutato il collegamento."))
                client.cancel()
                return
            }
            if !rest.isEmpty { _ = await Self.write(rest, to: client) }
        } catch {
            onProblem?(String(localized: "Il collegamento con casa si è interrotto."))
            client.cancel()
            return
        }
        await withTaskGroup(of: Void.self) { group in
            // Phone → home.
            group.addTask {
                while let data = await Self.read(client) {
                    do { try await send.writeAll(buf: data) } catch { break }
                }
                try? await send.finish()
            }
            // Home → phone.
            group.addTask {
                while true {
                    guard let data = try? await recv.read(sizeLimit: 64 * 1024), !data.isEmpty else { break }
                    guard await Self.write(data, to: client) else { break }
                }
                client.cancel()
            }
            await group.waitForAll()
        }
        try? await recv.stop(errorCode: 0)
        client.cancel()
    }

    /// The next bytes from the app, or nil when it closed the connection.
    private static func read(_ client: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            client.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if complete || error != nil {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private static func write(_ data: Data, to client: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            client.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
}

/// How the phone reaches Jade-Server right now.
struct BridgePath: Equatable, Sendable {
    let isRelay: Bool
    let rttMs: Int

    /// The same as `text` on its own, as a value next to a row's name.
    var title: String { (isRelay ? String(localized: "Tramite relay") : String(localized: "Diretto")) + ", \(rttMs) ms" }
    var text: String { (isRelay ? String(localized: "tramite relay") : String(localized: "diretto")) + ", \(rttMs) ms" }
}

/// The iroh connection to Jade-Server, dialled again when it drops (a new network, the phone asleep).
private actor BridgeLink {
    private let info: BridgeInfo
    private var endpoint: Endpoint?
    private var current: Connection?

    init(info: BridgeInfo) { self.info = info }

    func connection() async throws -> Connection {
        if let current { return current }
        guard let ticketText = info.ticket else { throw JadeServerError.unreachable }
        let endpoint: Endpoint
        if let existing = self.endpoint {
            endpoint = existing
        } else {
            let relayMode = try JamNetwork.customRelay.map { try RelayMode.customFromUrls(urls: [$0]) }
            endpoint = try await Endpoint.bind(options: EndpointOptions(preset: presetN0(), alpns: nil, relayMode: relayMode))
            self.endpoint = endpoint
        }
        let ticket = try EndpointTicket.fromString(str: ticketText)
        let connection = try await endpoint.connect(addr: ticket.endpointAddr(), alpn: JadeBridge.alpn)
        current = connection
        return connection
    }

    /// A new stream; if the connection died, dials once more and tries again.
    func openStream() async throws -> BiStream {
        do {
            return try await connection().openBi()
        } catch {
            current = nil
            return try await connection().openBi()
        }
    }

    func path() -> BridgePath? {
        guard let current else { return nil }
        let paths = current.paths()
        guard let path = paths.first(where: \.isSelected) ?? paths.first else { return nil }
        return BridgePath(isRelay: path.isRelay, rttMs: Int(path.rttMs))
    }

    func close() async {
        try? current?.close(errorCode: 0, reason: Data("bye".utf8))
        current = nil
        if let endpoint { try? await endpoint.close() }
        endpoint = nil
    }
}
