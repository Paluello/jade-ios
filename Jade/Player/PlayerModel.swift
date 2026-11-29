import AVFoundation
import MediaPlayer
import Observation
import UIKit
import JadeCore
import JellyfinKit

/// Plays a queue of tracks, from the downloaded file when there is one, else streaming from Jellyfin,
/// with lock screen and Control Center controls.
@Observable @MainActor
final class PlayerModel {
    private(set) var playQueue = PlayQueue<TrackRecord>()
    var queue: [TrackRecord] { playQueue.items }
    var index: Int { playQueue.index }
    /// Whether the current song plays from the device.
    private(set) var isLocal = false
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    /// Album of the current track, for its cover.
    private(set) var currentAlbum: AlbumRecord?
    /// Whether the current song is liked; kept here so the heart updates at once.
    var currentLiked = false

    var current: TrackRecord? { playQueue.current }
    var hasNext: Bool { playQueue.hasNext }

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var session: JellyfinSession?
    @ObservationIgnored private var deviceId = ""
    @ObservationIgnored private var database: AppDatabase?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var remoteConfigured = false
    @ObservationIgnored private var localFile: @MainActor (String) -> URL? = { _ in nil }
    /// Called when a play is closed in the database, to send it on (Jellyfin, Jade-Server).
    @ObservationIgnored var onPlayFinished: @MainActor () -> Void = {}

    // The play being listened to: its database row (once written) and the seconds actually heard,
    // which leave out seeks and pauses.
    @ObservationIgnored private var playRow: Task<Int64?, Never>?
    @ObservationIgnored private var listened: Double = 0
    @ObservationIgnored private var listenedSaved: Double = 0
    @ObservationIgnored private var lastTick: Double?

    func configure(session: JellyfinSession, deviceId: String, database: AppDatabase, localFile: @escaping @MainActor (String) -> URL?) {
        self.localFile = localFile
        self.session = session
        self.deviceId = deviceId
        self.database = database
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                self.countListening(at: self.currentTime)
                if let seconds = self.player.currentItem?.duration.seconds, seconds.isFinite { self.duration = seconds }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackEnded() }
        }
        configureRemoteCommands()
    }

    func play(_ tracks: [TrackRecord], startAt start: Int) {
        guard !tracks.isEmpty else { return }
        playQueue = PlayQueue(items: tracks, index: start)
        loadCurrent(autoplay: true)
    }

    /// "Riproduci dopo". With nothing playing, starts playing them.
    func playNext(_ tracks: [TrackRecord]) {
        guard !tracks.isEmpty else { return }
        let wasEmpty = current == nil
        playQueue.insertNext(tracks)
        if wasEmpty { loadCurrent(autoplay: true) }
    }

    /// "Aggiungi in coda". With nothing playing, starts playing them.
    func addToQueue(_ tracks: [TrackRecord]) {
        guard !tracks.isEmpty else { return }
        let wasEmpty = current == nil
        playQueue.append(tracks)
        if wasEmpty { loadCurrent(autoplay: true) }
    }

    func jump(to position: Int) {
        guard position != index, queue.indices.contains(position) else { return }
        playQueue.select(position)
        loadCurrent(autoplay: true)
    }

    func removeFromQueue(at position: Int) { playQueue.remove(at: position) }

    func moveUpcoming(from source: IndexSet, to destination: Int) { playQueue.moveUpcoming(from: source, to: destination) }

    /// Fills the player without streaming anything (demo screenshots).
    func showPreview(_ tracks: [TrackRecord], at start: Int, album: AlbumRecord?) {
        playQueue = PlayQueue(items: tracks, index: start)
        currentAlbum = album
        duration = current?.durationSeconds ?? 0
        currentTime = duration * 0.38
        isPlaying = true
        currentLiked = true
    }

    func togglePlayPause() {
        guard let track = current else { return }
        if isPlaying {
            player.pause()
            savePlayProgress()
        } else {
            // Playing again a song that had ended (end of the queue) is a new play.
            if playRow == nil { beginPlay(track) }
            player.play()
        }
        isPlaying.toggle()
        updateNowPlaying()
    }

    func next() {
        guard hasNext else { return }
        playQueue.select(index + 1)
        loadCurrent(autoplay: true)
    }

    /// Like Apple Music: past the first seconds, "previous" restarts the song.
    func previous() {
        if currentTime > 3 || index == 0 {
            seek(to: 0)
        } else {
            playQueue.select(index - 1)
            loadCurrent(autoplay: true)
        }
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        currentTime = seconds
        updateNowPlaying()
    }

    func stop() {
        endPlay(endedByUser: false)
        player.pause()
        player.replaceCurrentItem(with: nil)
        playQueue = PlayQueue()
        isPlaying = false
        currentTime = 0
        duration = 0
        currentAlbum = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Internals

    private func loadCurrent(autoplay: Bool) {
        guard let track = current, let session else { return }
        // Moving to another song closes the play of the one before (a skip if it lasted under 30 seconds).
        endPlay(endedByUser: true)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        let local = localFile(track.id)
        isLocal = local != nil
        let url = local ?? JellyfinURLs.audioStream(session: session, deviceId: deviceId, itemId: track.id)
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        currentTime = 0
        duration = track.durationSeconds ?? 0
        currentAlbum = track.albumId.flatMap { try? database?.album(id: $0) }
        currentLiked = ((try? database?.track(id: track.id)) ?? track).isFavorite
        if autoplay {
            player.play()
            isPlaying = true
        }
        updateNowPlaying()
        loadArtwork()
        beginPlay(track)
    }

    private func trackEnded() {
        endPlay(endedByUser: false)
        if hasNext {
            next()
        } else {
            isPlaying = false
            seek(to: 0)
        }
    }

    // MARK: - Plays

    private func beginPlay(_ track: TrackRecord) {
        guard let database else { return }
        let id = track.id
        let duration = track.durationSeconds
        listened = 0
        listenedSaved = 0
        lastTick = nil
        playRow = Task { try? await database.startPlay(trackId: id, durationSeconds: duration) }
    }

    private func endPlay(endedByUser: Bool) {
        guard let database, let row = playRow else { return }
        playRow = nil
        let seconds = listened
        let finished = onPlayFinished
        Task { @MainActor in
            guard let id = await row.value else { return }
            try? await database.finishPlay(id: id, secondsPlayed: seconds, endedByUser: endedByUser)
            finished()
        }
    }

    /// Adds the time heard since the last tick (every half second while playing). Jumps from seeking are left out.
    private func countListening(at time: Double) {
        defer { lastTick = time }
        guard isPlaying, playRow != nil, let last = lastTick else { return }
        let delta = time - last
        guard delta > 0, delta < 1.5 else { return }
        listened += delta
        if listened - listenedSaved >= 15 { savePlayProgress() }
    }

    private func savePlayProgress() {
        guard let database, let row = playRow else { return }
        listenedSaved = listened
        let seconds = listened
        Task { if let id = await row.value { try? await database.updatePlay(id: id, secondsPlayed: seconds) } }
    }

    private func updateNowPlaying() {
        guard let track = current else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyTitle] = track.name
        info[MPMediaItemPropertyArtist] = track.artistNames ?? track.albumArtistName
        info[MPMediaItemPropertyAlbumTitle] = currentAlbum?.name
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork() {
        guard let session, let album = currentAlbum else { return }
        let url = JellyfinURLs.image(session: session, itemId: album.id, tag: album.imageTag, maxWidth: 600)
        let trackId = current?.id
        Task {
            // The shared URL cache keeps covers already seen, so this works offline too.
            guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)), let image = UIImage(data: data) else { return }
            guard self.current?.id == trackId else { return }
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
            var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    private func configureRemoteCommands() {
        guard !remoteConfigured else { return }
        remoteConfigured = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if self?.isPlaying == false { self?.togglePlayPause() } }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if self?.isPlaying == true { self?.togglePlayPause() } }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}
