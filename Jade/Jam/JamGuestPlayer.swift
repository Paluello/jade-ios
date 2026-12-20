import AVFoundation
import IrohLib
import MediaPlayer
import Observation
import UIKit
import JadeJam

/// Plays on a guest's phone the song the host is playing, at the same point. The audio comes from the
/// host through iroh: AVPlayer asks for pieces of the file, and the loader fetches them from the host.
@Observable @MainActor
final class JamGuestPlayer {
    /// The guest turned the music off on their phone (they stay in the room and see the queue).
    private(set) var isMuted = false
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var loader: JamResourceLoader?
    @ObservationIgnored private var connection: Connection?
    @ObservationIgnored private var loadedTrackId: String?
    @ObservationIgnored private var loadedTrack: JamTrack?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    /// Where to go once the song is ready (a seek before that is not reliable).
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var lastSeekAt = Date.distantPast
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var artwork: UIImage?

    func connect(_ connection: Connection) {
        self.connection = connection
        loader = JamResourceLoader(connection: connection)
        player.automaticallyWaitsToMinimizeStalling = true
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    self?.currentTime = time.seconds.isFinite ? time.seconds : 0
                    self?.isPlaying = self?.player.timeControlStatus != .paused
                }
            }
        }
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        statusObservation = nil
        loadedTrackId = nil
        loadedTrack = nil
        loader = nil
        connection = nil
        pendingSeek = nil
        isPlaying = false
        isMuted = false
        currentTime = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggleMute(state: JamRoomState?, hostNowMs: Int64) {
        isMuted.toggle()
        if isMuted {
            player.pause()
        } else if let state {
            // Back in: jump to where the host is now.
            lastSeekAt = .distantPast
            follow(state, hostNowMs: hostNowMs)
        }
        updateNowPlaying()
    }

    /// Brings the player to the host's song and point.
    func follow(_ state: JamRoomState, hostNowMs: Int64) {
        guard let track = state.current, let loader else {
            if loadedTrackId != nil {
                player.pause()
                player.replaceCurrentItem(with: nil)
                loadedTrackId = nil
                loadedTrack = nil
            }
            return
        }
        // A little ahead: the first piece of a song takes a moment to arrive.
        let expected = state.expectedPosition(atHostTimeMs: hostNowMs)
        if track.id != loadedTrackId {
            load(track, loader: loader)
            pendingSeek = state.isPlaying ? expected + 0.8 : expected
        } else if let item = player.currentItem, item.status == .readyToPlay, Date().timeIntervalSince(lastSeekAt) > 3,
                  JamSync.needsSeek(actual: player.currentTime().seconds, expected: expected) {
            seek(to: state.isPlaying ? expected + 0.3 : expected)
        }
        if state.isPlaying, !isMuted {
            if player.timeControlStatus == .paused {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                try? AVAudioSession.sharedInstance().setActive(true)
                player.play()
            }
        } else if player.timeControlStatus != .paused {
            player.pause()
        }
        updateNowPlaying()
    }

    private func load(_ track: JamTrack, loader: JamResourceLoader) {
        var components = URLComponents()
        components.scheme = JamResourceLoader.scheme
        components.host = "audio"
        components.path = "/" + track.id
        components.queryItems = [URLQueryItem(name: "c", value: track.container ?? "")]
        let asset = AVURLAsset(url: components.url!)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 10
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let ready = item.status == .readyToPlay
            Task { @MainActor in
                guard let self, ready, let target = self.pendingSeek else { return }
                self.pendingSeek = nil
                self.seek(to: target)
            }
        }
        player.replaceCurrentItem(with: item)
        loadedTrackId = track.id
        loadedTrack = track
        artwork = nil
    }

    private func seek(to seconds: Double) {
        lastSeekAt = Date()
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// A whole small file from the host (a cover).
    func fetch(_ request: JamStreamRequest) async -> Data? {
        guard let loader else { return nil }
        return await loader.fetchAll(request)
    }

    func setArtwork(_ image: UIImage) {
        artwork = image
        updateNowPlaying()
    }

    /// Lock screen: what is playing in the room.
    private func updateNowPlaying() {
        guard let track = loadedTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.name,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0,
            MPNowPlayingInfoPropertyPlaybackRate: player.timeControlStatus == .paused ? 0.0 : 1.0,
        ]
        if let artist = track.artist { info[MPMediaItemPropertyArtist] = artist }
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = track.durationSeconds { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let image = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

/// Answers AVPlayer's requests for pieces of a song with bytes fetched from the host.
final class JamResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "jadejam"
    let queue = DispatchQueue(label: "jade.jam.loader")
    private let connection: Connection
    /// Requests being served, to stop them when AVPlayer no longer needs them.
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(connection: Connection) { self.connection = connection }

    /// AVFoundation's requests are not Sendable; they are only touched on `queue`.
    private struct Box: @unchecked Sendable { let request: AVAssetResourceLoadingRequest }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        let trackId = String(url.path.dropFirst())
        let container = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "c" }?.value
        let offset = loadingRequest.dataRequest?.requestedOffset ?? 0
        let length: Int64? = loadingRequest.dataRequest.map { $0.requestsAllDataToEndOfResource ? nil : Int64($0.requestedLength) } ?? 2
        let box = Box(request: loadingRequest)
        let key = ObjectIdentifier(loadingRequest)
        running[key] = Task { [weak self] in
            await self?.serve(box, request: JamStreamRequest(kind: .audio, id: trackId, offset: offset, length: length), container: container)
            self?.queue.async { self?.running[key] = nil }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        running.removeValue(forKey: ObjectIdentifier(loadingRequest))?.cancel()
    }

    private func serve(_ box: Box, request: JamStreamRequest, container: String?) async {
        do {
            let channel = JamChannel(try await connection.openBi())
            try await channel.write(JamOpening.media(request))
            guard let response = try await channel.next(JamStreamResponse.self), response.ok else {
                queue.async { box.request.finishLoading(with: URLError(.resourceUnavailable)) }
                return
            }
            queue.async {
                if let info = box.request.contentInformationRequest {
                    info.contentType = response.contentType ?? JamContentType.uti(forContainer: container)
                    info.contentLength = response.totalLength
                    info.isByteRangeAccessSupported = true
                }
            }
            while !Task.isCancelled, let data = try await channel.nextRaw() {
                queue.async { box.request.dataRequest?.respond(with: data) }
            }
            if Task.isCancelled {
                await channel.stopReading()
                return
            }
            queue.async { if !box.request.isCancelled { box.request.finishLoading() } }
        } catch {
            queue.async { if !box.request.isCancelled { box.request.finishLoading(with: error) } }
        }
    }

    func fetchAll(_ request: JamStreamRequest) async -> Data? {
        do {
            let channel = JamChannel(try await connection.openBi())
            try await channel.write(JamOpening.media(request))
            guard let response = try await channel.next(JamStreamResponse.self), response.ok else { return nil }
            var data = Data()
            while let piece = try await channel.nextRaw() {
                data.append(piece)
                if data.count > 8 << 20 { return nil }
            }
            return data
        } catch {
            return nil
        }
    }
}
