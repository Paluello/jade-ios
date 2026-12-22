import Foundation
import IrohLib
import Observation
import UIKit
import JadeJam

/// "Ascolta insieme", the side of who is invited: connects to the host's phone, shows its queue,
/// sends edits and searches, and plays the music the host sends, in step with it.
/// Works without a Jellyfin account: everything comes from the host.
@Observable @MainActor
final class JamGuestModel {
    enum Status: Equatable {
        case idle
        case connecting(hostName: String?)
        case joined
        case ended(String)
    }

    private(set) var status: Status = .idle
    private(set) var state: JamRoomState?
    private(set) var myId: String?
    /// Covers already received from the host, by album id.
    private(set) var covers: [String: UIImage] = [:]
    /// How the phones are connected, for the check line under the player ("Diretto · 40 ms").
    private(set) var linkInfo: String?
    let player = JamGuestPlayer()

    var isActive: Bool {
        switch status {
        case .connecting, .joined: true
        default: false
        }
    }

    @ObservationIgnored private var endpoint: Endpoint?
    @ObservationIgnored private var connection: Connection?
    @ObservationIgnored private var channel: JamChannel?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var clock = JamClock()
    @ObservationIgnored private var nextRequestId = 1
    @ObservationIgnored private var waiting: [Int: CheckedContinuation<JamMessage?, Never>] = [:]
    @ObservationIgnored private var coversAsked: Set<String> = []

    var hostTimeNowMs: Int64 { clock.hostTime(fromGuestMs: JamNetwork.nowMs()) }

    func join(_ invite: JamInvite.Parsed, name: String) async {
        guard !isActive else { return }
        status = .connecting(hostName: invite.hostName)
        state = nil
        clock = JamClock()
        do {
            let ticket = try EndpointTicket.fromString(str: invite.ticket)
            let endpoint = try await JamNetwork.bind(accepting: false)
            self.endpoint = endpoint
            let connection = try await endpoint.connect(addr: ticket.endpointAddr(), alpn: Jam.alpn)
            self.connection = connection
            let channel = JamChannel(try await connection.openBi())
            self.channel = channel
            try await channel.write(JamOpening.control(name: name, version: Jam.protocolVersion))
            player.connect(connection)
            tasks.append(Task { [weak self] in await self?.listen(channel) })
            tasks.append(Task { [weak self] in await self?.pingLoop(channel) })
            tasks.append(Task { [weak self] in await self?.syncLoop() })
            tasks.append(Task { [weak self] in await self?.linkLoop(connection) })
        } catch {
            await end(String(localized: "Non riesco a raggiungere \(invite.hostName ?? String(localized: "chi ti ha invitato")). Controlla che la stanza sia ancora aperta e riprova."))
        }
    }

    /// Demo (screenshots): in Mattia's room, with a queue some friends added to.
    func showDemo(_ demo: JamRoomState) {
        state = demo
        myId = demo.guests.first?.id
        linkInfo = String(localized: "Diretto · 24 ms")
        status = .joined
    }

    /// The song can be heard on this phone (the host is playing, and it isn't paused here).
    var isSounding: Bool { state?.isPlaying == true && !player.isMuted }

    /// Play/pause on a guest's phone: only here, the room goes on.
    func togglePlayHere() {
        player.toggleMute(state: state, hostNowMs: hostTimeNowMs)
    }

    /// The lock screen's buttons while in the room. False when not in one.
    func handleRemote(_ action: PlayerModel.RemoteAction) -> Bool {
        guard isActive else { return false }
        switch action {
        case .play: if player.isMuted { togglePlayHere() }
        case .pause: if !player.isMuted { togglePlayHere() }
        case .toggle: togglePlayHere()
        case .skip: break
        }
        return true
    }

    func leave() async {
        await end(nil)
    }

    /// Back to idle once the guest has read why the room ended.
    func dismiss() {
        if case .ended = status { status = .idle }
    }

    private func end(_ reason: String?) async {
        tasks.forEach { $0.cancel() }
        tasks = []
        for continuation in waiting.values { continuation.resume(returning: nil) }
        waiting = [:]
        player.stop()
        await channel?.finish()
        try? connection?.close(errorCode: 0, reason: Data("bye".utf8))
        if let endpoint { try? await endpoint.close() }
        channel = nil
        connection = nil
        endpoint = nil
        state = nil
        myId = nil
        coversAsked = []
        covers = [:]
        linkInfo = nil
        status = reason.map { .ended($0) } ?? .idle
    }

    // MARK: - Messages

    private func listen(_ channel: JamChannel) async {
        while !Task.isCancelled {
            let message: JamMessage?
            do { message = try await channel.next(JamMessage.self) } catch { message = nil }
            guard let message else {
                if !Task.isCancelled { await end(String(localized: "La connessione con la stanza si è interrotta.")) }
                return
            }
            await handle(message)
        }
    }

    private func handle(_ message: JamMessage) async {
        switch message {
        case .welcome(let guestId):
            myId = guestId
            status = .joined
        case .pong(let guestTime, let hostTime):
            clock.add(sentMs: guestTime, hostMs: hostTime, receivedMs: JamNetwork.nowMs())
        case .state(let newState):
            guard newState.revision >= (state?.revision ?? 0) else { return }
            state = newState
            if clock.isReady { player.follow(newState, hostNowMs: hostTimeNowMs) }
            askCovers(newState)
        case .searchResults(let id, _, _), .tracks(let id, _):
            waiting.removeValue(forKey: id)?.resume(returning: message)
        case .refused(let reason), .closed(let reason):
            await end(reason)
        default:
            break
        }
    }

    /// Quick pings at first (the clock matters for the first song), then one every 15 seconds.
    private func pingLoop(_ channel: JamChannel) async {
        var count = 0
        while !Task.isCancelled {
            try? await channel.write(JamMessage.ping(guestTimeMs: JamNetwork.nowMs()))
            count += 1
            try? await Task.sleep(for: count < 6 ? .milliseconds(300) : .seconds(15))
        }
    }

    /// Keeps the player in step between states (a late start, a slow network).
    private func syncLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if let state, clock.isReady { player.follow(state, hostNowMs: hostTimeNowMs) }
        }
    }

    private func linkLoop(_ connection: Connection) async {
        while !Task.isCancelled {
            let paths = connection.paths()
            if let path = paths.first(where: \.isSelected) ?? paths.first {
                linkInfo = "\(path.isRelay ? String(localized: "Tramite relay") : String(localized: "Diretto")) · \(path.rttMs) ms"
            } else {
                linkInfo = String(localized: "Cerco la strada…")
            }
            if !clock.isReady { linkInfo = (linkInfo ?? "") + String(localized: " · orologio non ancora allineato") }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    // MARK: - What the guest does

    func send(_ edit: JamEdit) {
        guard let channel, var current = state else { return }
        // Shown at once; the host's next state confirms it (or puts things back).
        let result = JamQueueRules.applied(edit, to: current.queue, currentIndex: current.currentIndex)
        let names = Dictionary(zip(current.queue.map(\.id), current.addedBy), uniquingKeysWith: { first, _ in first })
        current.addedBy = result.queue.map { names[$0.id] ?? nil }
        current.queue = result.queue
        current.currentIndex = result.currentIndex
        state = current
        Task { try? await channel.write(JamMessage.edit(edit)) }
    }

    func search(_ text: String) async -> (tracks: [JamTrack], albums: [JamAlbum]) {
        guard case .searchResults(_, let tracks, let albums)? = await ask({ .search(requestId: $0, text: text) }) else { return ([], []) }
        return (tracks, albums)
    }

    func tracks(ofAlbum id: String) async -> [JamTrack] {
        guard case .tracks(_, let tracks)? = await ask({ .albumTracks(requestId: $0, albumId: id) }) else { return [] }
        return tracks
    }

    private func ask(_ make: (Int) -> JamMessage) async -> JamMessage? {
        guard let channel else { return nil }
        let id = nextRequestId
        nextRequestId += 1
        let message = make(id)
        return await withCheckedContinuation { continuation in
            waiting[id] = continuation
            Task { try? await channel.write(message) }
        }
    }

    private func askCovers(_ state: JamRoomState) {
        let ids = ([state.current].compactMap { $0 } + Array(state.upcoming.prefix(20))).compactMap(\.albumId)
        for id in ids { askCover(id) }
        // A new song from an album whose cover is already here.
        if let id = state.current?.albumId, let image = covers[id] { player.setArtwork(image) }
    }

    /// Asks the host for a cover, once.
    func askCover(_ id: String) {
        guard connection != nil, coversAsked.insert(id).inserted else { return }
        Task { [weak self] in
            guard let self, let data = await self.player.fetch(JamStreamRequest(kind: .cover, id: id)), let image = UIImage(data: data) else { return }
            self.covers[id] = image
            if self.state?.current?.albumId == id { self.player.setArtwork(image) }
        }
    }
}
