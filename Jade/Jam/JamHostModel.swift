import Foundation
import IrohLib
import Observation
import JadeCore
import JadeJam
import JellyfinKit

/// "Ascolta insieme", the side of who invites: this phone keeps playing as usual, and sends its queue,
/// where the song is, and the music itself to up to five guests, through iroh (direct when the networks
/// allow it, else through a relay). Guests can add, remove and move songs in the queue.
@Observable @MainActor
final class JamHostModel {
    enum Status: Equatable {
        case off
        case starting
        case open(invite: URL)
        case failed(String)
    }

    private(set) var status: Status = .off
    private(set) var guests: [JamGuest] = []
    var isOpen: Bool { if case .open = status { return true } else { return false } }

    private struct Link {
        let guest: JamGuest
        let connection: Connection
        let channel: JamChannel
    }

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var endpoint: Endpoint?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var links: [String: Link] = [:]
    /// Who added which song, by song id (the last guest who added it).
    @ObservationIgnored private var addedBy: [String: String] = [:]
    @ObservationIgnored private var albumNames: [String: String] = [:]
    @ObservationIgnored private var lastSent: JamRoomState?
    @ObservationIgnored private var lastSentAt: Int64 = 0
    @ObservationIgnored private var revision = 0

    func attach(_ app: AppModel) { self.app = app }

    var hostName: String {
        let saved = UserDefaults.standard.string(forKey: JamNetwork.nameKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return saved.isEmpty ? (app?.session?.userName ?? "Jade") : saved
    }

    func open() async {
        guard !isOpen, status != .starting else { return }
        status = .starting
        do {
            let endpoint = try await JamNetwork.bind(accepting: true)
            self.endpoint = endpoint
            await JamNetwork.waitOnline(endpoint)
            let ticket = try EndpointTicket.fromAddr(addr: endpoint.addr())
            status = .open(invite: JamInvite.link(ticket: ticket.description, hostName: hostName))
            tasks.append(Task { [weak self] in await self?.acceptLoop(endpoint) })
            tasks.append(Task { [weak self] in await self?.broadcastLoop() })
        } catch {
            status = .failed(String(localized: "Non riesco ad aprire la stanza: \(error.localizedDescription)"))
            await closeEndpoint()
        }
    }

    /// Demo (screenshots): an open room with two friends in.
    func showDemo() {
        guests = [JamGuest(id: "g1", name: "Giulia"), JamGuest(id: "g2", name: "Tommaso")]
        status = .open(invite: JamInvite.link(ticket: String(repeating: "demo", count: 30), hostName: hostName))
    }

    func close() async {
        guard status != .off else { return }
        for link in links.values {
            try? await link.channel.write(JamMessage.closed(reason: String(localized: "\(hostName) ha chiuso la stanza.")))
            await link.channel.finish()
        }
        await closeEndpoint()
        status = .off
    }

    func remove(_ guest: JamGuest) async {
        guard let link = links[guest.id] else { return }
        try? await link.channel.write(JamMessage.closed(reason: String(localized: "\(hostName) ti ha fatto uscire dalla stanza.")))
        await link.channel.finish()
        try? link.connection.close(errorCode: 0, reason: Data("removed".utf8))
        drop(guest.id)
    }

    private func closeEndpoint() async {
        tasks.forEach { $0.cancel() }
        tasks = []
        links = [:]
        guests = []
        addedBy = [:]
        lastSent = nil
        if let endpoint { try? await endpoint.close() }
        endpoint = nil
    }

    // MARK: - Guests

    private func acceptLoop(_ endpoint: Endpoint) async {
        while !Task.isCancelled, let incoming = await endpoint.acceptNext() {
            Task { [weak self] in
                guard let connection = try? await incoming.accept().connect() else { return }
                await self?.serve(connection)
            }
        }
    }

    /// Every stream a guest opens: the first is the conversation, the others are pieces of files.
    private func serve(_ connection: Connection) async {
        while !Task.isCancelled {
            guard let stream = try? await connection.acceptBi() else { break }
            Task { [weak self] in
                let channel = JamChannel(stream)
                guard let opening = try? await channel.next(JamOpening.self) else { return }
                switch opening {
                case .control(let name, let version):
                    await self?.converse(connection: connection, channel: channel, name: name, version: version)
                case .media(let request):
                    await self?.sendFile(request, on: channel)
                }
            }
        }
    }

    private func converse(connection: Connection, channel: JamChannel, name: String, version: Int) async {
        guard version == Jam.protocolVersion else {
            try? await channel.write(JamMessage.refused(reason: String(localized: "Tu e \(hostName) avete versioni di Jade diverse: aggiornate l'app tutti e due.")))
            await channel.finish()
            return
        }
        guard links.count < Jam.maxGuests else {
            try? await channel.write(JamMessage.refused(reason: String(localized: "La stanza è piena: al massimo \(Jam.maxGuests) ospiti.")))
            await channel.finish()
            return
        }
        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let guest = JamGuest(id: UUID().uuidString, name: cleanName.isEmpty ? String(localized: "Ospite") : cleanName)
        links[guest.id] = Link(guest: guest, connection: connection, channel: channel)
        guests.append(guest)
        try? await channel.write(JamMessage.welcome(guestId: guest.id))
        broadcast(force: true)
        while let message = try? await channel.next(JamMessage.self) {
            await handle(message, from: guest, channel: channel)
        }
        drop(guest.id)
    }

    private func drop(_ guestId: String) {
        guard links.removeValue(forKey: guestId) != nil else { return }
        guests.removeAll { $0.id == guestId }
        broadcast(force: true)
    }

    private func handle(_ message: JamMessage, from guest: JamGuest, channel: JamChannel) async {
        switch message {
        case .ping(let guestTime):
            try? await channel.write(JamMessage.pong(guestTimeMs: guestTime, hostTimeMs: JamNetwork.nowMs()))
        case .edit(let edit):
            apply(edit, from: guest)
        case .search(let requestId, let text):
            let results: (tracks: [TrackRecord], albums: [AlbumRecord]) = (try? app?.database?.roomSearch(text, limit: 30)) ?? ([], [])
            let tracks = results.tracks.map(jamTrack)
            let albums = results.albums.map { JamAlbum(id: $0.id, name: $0.name, artist: $0.albumArtistName, year: $0.year) }
            try? await channel.write(JamMessage.searchResults(requestId: requestId, tracks: tracks, albums: albums))
        case .albumTracks(let requestId, let albumId):
            let tracks = ((try? app?.database?.tracks(ofAlbum: albumId)) ?? []).map(jamTrack)
            try? await channel.write(JamMessage.tracks(requestId: requestId, tracks: tracks))
        default:
            break
        }
    }

    private func apply(_ edit: JamEdit, from guest: JamGuest) {
        guard let app else { return }
        let player = app.player
        let verdict = JamQueueRules.check(edit, queueIds: player.queue.map(\.id), currentIndex: player.current == nil ? nil : player.index)
        guard case .apply(let checked) = verdict else { broadcast(force: true); return }
        switch checked {
        case .add(let tracks, let next):
            // Only songs of this library: a guest can't make the host play something else.
            let records = (try? app.database?.tracks(ids: tracks.map(\.id))) ?? []
            guard !records.isEmpty else { break }
            for record in records { addedBy[record.id] = guest.name }
            // Through the app, which gets the player ready first: with nothing played yet on this phone, the
            // player didn't know the server, and the song showed as playing here without a sound.
            if next { app.playNext(records) } else { app.addToQueue(records) }
        case .remove(let position, _):
            player.removeFromQueue(at: position)
        case .move(let from, let to, _):
            player.moveUpcoming(from: IndexSet(integer: from), to: to)
        }
        broadcast(force: true)
    }

    // MARK: - State

    private func jamTrack(_ track: TrackRecord) -> JamTrack {
        JamTrack(id: track.id, name: track.name, artist: track.artistNames ?? track.albumArtistName,
                 album: track.albumId.flatMap(albumName), albumId: track.albumId,
                 durationSeconds: track.durationSeconds, container: track.container)
    }

    private func albumName(_ id: String) -> String? {
        if let name = albumNames[id] { return name }
        let name = (try? app?.database?.album(id: id))?.name
        albumNames[id] = name
        return name
    }

    private func snapshot() -> JamRoomState? {
        guard let player = app?.player else { return nil }
        let queue = player.queue
        return JamRoomState(
            hostName: hostName,
            queue: queue.map(jamTrack),
            currentIndex: player.current == nil ? nil : player.index,
            isPlaying: player.isPlaying && !player.isStalled,
            positionSeconds: player.currentTime,
            hostTimeMs: JamNetwork.nowMs(),
            addedBy: queue.map { addedBy[$0.id] },
            guests: guests,
            revision: revision
        )
    }

    /// Looks at the player twice a second and tells the guests when something changed: the queue, the
    /// song, play/pause, or a jump in the song. Every few seconds it sends the state anyway.
    private func broadcastLoop() async {
        while !Task.isCancelled {
            broadcast(force: false)
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func broadcast(force: Bool) {
        guard !links.isEmpty, var state = snapshot() else { return }
        if !force, let last = lastSent {
            let sameShape = last.queue == state.queue && last.currentIndex == state.currentIndex
                && last.isPlaying == state.isPlaying && last.addedBy == state.addedBy && last.guests == state.guests
            let drift = abs(last.expectedPosition(atHostTimeMs: state.hostTimeMs) - state.positionSeconds)
            let stale = state.hostTimeMs - lastSentAt > 10_000
            if sameShape, drift < 1.5, !stale { return }
        }
        revision += 1
        state.revision = revision
        lastSent = state
        lastSentAt = state.hostTimeMs
        let message = JamMessage.state(state)
        for link in links.values {
            let channel = link.channel
            Task { try? await channel.write(message) }
        }
    }

    // MARK: - Files

    private func sendFile(_ request: JamStreamRequest, on channel: JamChannel) async {
        switch request.kind {
        case .audio: await sendAudio(request, on: channel)
        case .cover: await sendCover(albumId: request.id, on: channel)
        }
        await channel.finish()
    }

    private func sendCover(albumId: String, on channel: JamChannel) async {
        guard let session = app?.session, let album = try? app?.database?.album(id: albumId) else {
            try? await channel.write(JamStreamResponse(ok: false, message: String(localized: "Copertina non trovata")))
            return
        }
        let url = JellyfinURLs.image(session: session, itemId: album.id, tag: album.imageTag, maxWidth: 600)
        guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)) else {
            try? await channel.write(JamStreamResponse(ok: false, message: String(localized: "Copertina non disponibile")))
            return
        }
        try? await channel.write(JamStreamResponse(ok: true, totalLength: Int64(data.count), contentType: "image"))
        try? await channel.writeRaw(data)
    }

    /// From the downloaded file when there is one (works away from home), else from Jellyfin, in pieces.
    private func sendAudio(_ request: JamStreamRequest, on channel: JamChannel) async {
        let container = (try? app?.database?.track(id: request.id))?.container
        let contentType = JamContentType.uti(forContainer: container)
        if let file = app?.downloads.localURL(for: request.id) {
            await sendLocal(file, request: request, contentType: contentType, on: channel)
        } else if let session = app?.session, app?.isOffline == false {
            await sendRemote(JellyfinURLs.staticAudio(session: session, itemId: request.id), request: request, contentType: contentType, on: channel)
        } else {
            try? await channel.write(JamStreamResponse(ok: false, message: String(localized: "Brano non disponibile senza connessione al server")))
        }
    }

    private nonisolated func sendLocal(_ file: URL, request: JamStreamRequest, contentType: String, on channel: JamChannel) async {
        guard let handle = try? FileHandle(forReadingFrom: file),
              let total = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value else {
            try? await channel.write(JamStreamResponse(ok: false, message: String(localized: "File non leggibile")))
            return
        }
        defer { try? handle.close() }
        try? await channel.write(JamStreamResponse(ok: true, totalLength: total, contentType: contentType))
        let start = min(max(request.offset, 0), total)
        let end = request.length.map { min(start + $0, total) } ?? total
        do {
            try handle.seek(toOffset: UInt64(start))
            var position = start
            while position < end, !Task.isCancelled {
                let count = Int(min(Int64(128 * 1024), end - position))
                guard let data = try handle.read(upToCount: count), !data.isEmpty else { break }
                try await channel.writeRaw(data)
                position += Int64(data.count)
            }
        } catch {
            // The guest stopped reading (skipped, left): nothing to do.
        }
    }

    private nonisolated func sendRemote(_ url: URL, request: JamStreamRequest, contentType: String, on channel: JamChannel) async {
        let piece: Int64 = 512 * 1024
        var position = max(request.offset, 0)
        var total: Int64?
        var end = request.length.map { position + $0 }
        var sentHeader = false
        while !Task.isCancelled {
            if let end, position >= end { break }
            if let total, position >= total { break }
            var urlRequest = URLRequest(url: url)
            let last = min(position + piece, end ?? Int64.max) - 1
            urlRequest.setValue("bytes=\(position)-\(last)", forHTTPHeaderField: "Range")
            guard let (data, response) = try? await URLSession.shared.data(for: urlRequest),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                if !sentHeader { try? await channel.write(JamStreamResponse(ok: false, message: String(localized: "Il server non risponde"))) }
                return
            }
            if total == nil {
                total = Self.totalLength(http, received: Int64(data.count), offset: position)
                if let total { end = min(end ?? total, total) }
            }
            if !sentHeader {
                sentHeader = true
                guard (try? await channel.write(JamStreamResponse(ok: true, totalLength: total ?? 0, contentType: contentType))) != nil else { return }
            }
            // A server that ignores ranges answers 200 with the whole file: send only what was asked.
            var body = data
            if http.statusCode == 200, position > 0 { body = data.count > Int(position) ? data.subdata(in: Int(position)..<data.count) : Data() }
            if let end { body = body.prefix(Int(max(0, end - position))) }
            guard !body.isEmpty, (try? await channel.writeRaw(body)) != nil else { return }
            position += Int64(body.count)
            if http.statusCode == 200 { break }
        }
    }

    /// "Content-Range: bytes 0-524287/31234567" → 31234567.
    private nonisolated static func totalLength(_ response: HTTPURLResponse, received: Int64, offset: Int64) -> Int64? {
        if let range = response.value(forHTTPHeaderField: "Content-Range"), let slash = range.lastIndex(of: "/"),
           let total = Int64(range[range.index(after: slash)...]) {
            return total
        }
        if response.statusCode == 200 { return received }
        return nil
    }
}
