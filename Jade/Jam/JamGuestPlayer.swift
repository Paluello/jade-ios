import AVFoundation
import IrohLib
import MediaPlayer
import Observation
import UIKit
import JadeJam

/// Plays on a guest's phone the song the host is playing, at the same point. The audio comes from the
/// host through iroh: AVPlayer asks a small local web server (JamLocalServer) for the song, and the
/// server fetches the bytes from the host.
@Observable @MainActor
final class JamGuestPlayer {
    /// The guest turned the music off on their phone (they stay in the room and see the queue).
    private(set) var isMuted = false
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false
    /// Why the song doesn't play, when something went wrong (shown to the guest, to find the cause).
    private(set) var problem: String?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var server: JamLocalServer?
    @ObservationIgnored private var port: UInt16?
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
        let server = JamLocalServer(connection: connection)
        server.onProblem = { [weak self] message in
            Task { @MainActor in self?.problem = message }
        }
        self.server = server
        Task {
            do {
                let port = try await server.start()
                if self.server === server { self.port = port }
            } catch {
                self.problem = String(localized: "Il lettore non parte: \(error.localizedDescription)")
            }
        }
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
        server?.stop()
        server = nil
        port = nil
        connection = nil
        pendingSeek = nil
        isPlaying = false
        isMuted = false
        problem = nil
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
        guard let track = state.current, let server, let port else {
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
            load(track, server: server, port: port)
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

    private func load(_ track: JamTrack, server: JamLocalServer, port: UInt16) {
        server.remember(track)
        let item = AVPlayerItem(url: server.url(for: track, port: port))
        item.preferredForwardBufferDuration = 10
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let ready = item.status == .readyToPlay
            let failure = item.status == .failed ? (item.error?.localizedDescription ?? String(localized: "errore sconosciuto")) : nil
            Task { @MainActor in
                if let failure { self?.problem = String(localized: "Il lettore non riesce a leggere il brano: \(failure)") }
                if ready { self?.problem = nil }
                guard let self, ready, let target = self.pendingSeek else { return }
                self.pendingSeek = nil
                self.seek(to: target)
            }
        }
        player.replaceCurrentItem(with: item)
        loadedTrackId = track.id
        loadedTrack = track
        artwork = nil
        problem = nil
    }

    private func seek(to seconds: Double) {
        lastSeekAt = Date()
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// A whole small file from the host (a cover).
    func fetch(_ request: JamStreamRequest) async -> Data? {
        guard let connection else { return nil }
        return await JamFetch.all(request, over: connection)
    }

    func setArtwork(_ image: UIImage) {
        guard artwork !== image else { return }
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

/// A whole small file from the host (a cover), on a stream of its own.
enum JamFetch {
    static func all(_ request: JamStreamRequest, over connection: Connection) async -> Data? {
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
