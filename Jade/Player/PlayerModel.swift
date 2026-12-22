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
    var currentLiked = false {
        didSet { MPRemoteCommandCenter.shared().likeCommand.isActive = currentLiked }
    }
    /// The heart on the lock screen and in Control Center (AppModel saves it to Jellyfin).
    @ObservationIgnored var onToggleLike: @MainActor () -> Void = {}

    var current: TrackRecord? { playQueue.current }
    var hasNext: Bool { playQueue.hasNext }

    /// Shuffle, like Spotify: off, on, or smart (on, plus a suggested song from your library every
    /// few songs). Kept between launches.
    enum ShuffleMode: String { case off, on, smart }
    private(set) var shuffleMode = ShuffleMode(rawValue: UserDefaults.standard.string(forKey: "jade.shuffle") ?? "") ?? .off
    /// Repeat: off, the whole queue (an album, a playlist), or the song playing. Kept between launches.
    enum RepeatMode: String { case off, all, one }
    private(set) var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "jade.repeat") ?? "") ?? .off
    /// "Avanti" works at the end of the queue when repeating it.
    var canGoNext: Bool { hasNext || (repeatMode == .all && !queue.isEmpty) }
    /// Songs smart shuffle added to the queue, shown as "Consigliato".
    private(set) var suggestedIds: Set<String> = []
    /// Smart shuffle wants more suggestions (AppModel asks Jade-Server or Jellyfin and calls `insertSuggestions`).
    @ObservationIgnored var onNeedSuggestions: @MainActor () -> Void = {}
    /// The songs after the current one in their order before shuffling, to go back to it.
    @ObservationIgnored private var unshuffled: [TrackRecord] = []

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var session: JellyfinSession?
    @ObservationIgnored private var deviceId = ""
    @ObservationIgnored private var database: AppDatabase?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    @ObservationIgnored private var foregroundObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    /// The user wants music playing (they pressed play, or picked a song). The system can pause the
    /// player behind our back (a voice message, a video in another app, headphones unplugged): this
    /// remembers whether to start again once the interruption is over.
    @ObservationIgnored private var wantsToPlay = false
    @ObservationIgnored private var remoteConfigured = false
    /// The song should be playing but nothing has come out for a few seconds (slow or broken stream).
    private(set) var isStalled = false
    /// Why there is no sound, once reopening the song hasn't helped.
    private(set) var problem: String?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var reopenings = 0
    @ObservationIgnored private var reopenPosition: Double = 0
    /// As a guest in a Jam the lock screen's buttons act on the room's music: true when it took the command.
    @ObservationIgnored var remoteOverride: @MainActor (RemoteAction) -> Bool = { _ in false }
    enum RemoteAction { case play, pause, toggle, skip }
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
        // The button follows the player, not what we last asked it: when iOS pauses the music
        // for another app's sound, the button shows "play" and one tap starts it again.
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.syncWithPlayer() }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            let reason = (info[AVAudioSessionInterruptionReasonKey] as? UInt).flatMap(AVAudioSession.InterruptionReason.init(rawValue:))
            MainActor.assumeIsolated { self?.handleInterruption(type, shouldResume: options.contains(.shouldResume), reason: reason) }
        }
        // Headphones unplugged: iOS pauses, and the music must not come back by itself later.
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated {
                self?.wantsToPlay = false
                self?.syncWithPlayer()
            }
        }
        foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncWithPlayer() }
        }
        configureRemoteCommands()
    }

    /// With shuffle on, the chosen song plays first and the others follow in random order.
    func play(_ tracks: [TrackRecord], startAt start: Int) {
        guard !tracks.isEmpty else { return }
        let first = min(max(start, 0), tracks.count - 1)
        suggestedIds = []
        if shuffleMode == .off {
            unshuffled = []
            playQueue = PlayQueue(items: tracks, index: first)
        } else {
            var rest = tracks
            let chosen = rest.remove(at: first)
            unshuffled = rest
            playQueue = PlayQueue(items: [chosen] + rest.shuffled(), index: 0)
        }
        loadCurrent(autoplay: true)
    }

    /// The whole queue → the song → off.
    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "jade.repeat")
    }

    /// Off → on → smart → off. Smart only when suggestions can be had (online).
    func cycleShuffle(smartAvailable: Bool) {
        switch shuffleMode {
        case .off: setShuffle(.on)
        case .on: setShuffle(smartAvailable ? .smart : .off)
        case .smart: setShuffle(.off)
        }
    }

    func setShuffle(_ mode: ShuffleMode) {
        let old = shuffleMode
        guard mode != old else { return }
        shuffleMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "jade.shuffle")
        if old == .off {
            unshuffled = Array(playQueue.upcoming)
            playQueue.replaceUpcoming(unshuffled.shuffled())
        }
        if old == .smart {
            playQueue.replaceUpcoming(playQueue.upcoming.filter { !suggestedIds.contains($0.id) })
            suggestedIds = current.map { suggestedIds.contains($0.id) ? [$0.id] : [] } ?? []
        }
        if mode == .off {
            playQueue.replaceUpcoming(SmartShuffle.restoreOrder(Array(playQueue.upcoming), original: unshuffled, id: \.id))
            unshuffled = []
        }
        if mode == .smart { onNeedSuggestions() }
    }

    /// Smart shuffle: one suggestion every 3 songs after the last one added; at the end of the queue they
    /// follow one another, so the music goes on. Songs already in the queue are left out.
    func insertSuggestions(_ tracks: [TrackRecord]) {
        guard shuffleMode == .smart, current != nil else { return }
        var seen = Set(queue.map(\.id))
        let fresh = tracks.filter { seen.insert($0.id).inserted }
        guard !fresh.isEmpty else { return }
        let upcoming = Array(playQueue.upcoming)
        let head = upcoming.lastIndex { suggestedIds.contains($0.id) }.map { $0 + 1 } ?? 0
        let tail = Array(upcoming[head...])
        let batch = Array(fresh.prefix(max(3, tail.count / 3)))
        playQueue.replaceUpcoming(Array(upcoming[..<head]) + SmartShuffle.interleave(tail, with: batch, every: 3))
        suggestedIds.formUnion(batch.map(\.id))
    }

    private var upcomingSuggestions: Int { playQueue.upcoming.filter { suggestedIds.contains($0.id) }.count }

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
        currentLiked = current?.isFavorite ?? false
    }

    /// Shows what the player is really doing. Buffering counts as playing.
    private func syncWithPlayer() {
        guard player.currentItem != nil else { return }
        let playing = player.timeControlStatus != .paused
        guard playing != isPlaying else { return }
        if !playing { savePlayProgress() }
        isPlaying = playing
        updateNowPlaying()
    }

    private func handleInterruption(_ type: AVAudioSession.InterruptionType?, shouldResume: Bool, reason: AVAudioSession.InterruptionReason?) {
        switch type {
        case .began:
            // An old interruption that iOS reports late, after the app was suspended: nothing stopped now.
            if reason == .appWasSuspended { return }
            syncWithPlayer()
        case .ended:
            // iOS says when the other app is done (a voice message, a call) and it's fine to go on.
            // Without that hint (most videos), the music stays paused, as in Apple Music.
            if shouldResume, wantsToPlay, current != nil {
                activateAudio()
                player.play()
                isPlaying = true
                updateNowPlaying()
            } else {
                syncWithPlayer()
            }
        default:
            break
        }
    }

    /// Demo (screenshots): a longer queue, mixed as the shuffle mode would mix it, always the same way.
    func showDemoQueue(adding more: [TrackRecord], suggestions: [TrackRecord]) {
        playQueue.append(more)
        guard shuffleMode != .off else { return }
        let upcoming = Array(playQueue.upcoming)
        unshuffled = upcoming
        playQueue.replaceUpcoming(upcoming.enumerated().sorted { ($0.offset * 3) % 7 < ($1.offset * 3) % 7 }.map(\.element))
        if shuffleMode == .smart { insertSuggestions(suggestions) }
    }

    func togglePlayPause() {
        // What the player is doing now, in case iOS paused it while the app was away.
        // (Without a song loaded, as in the demo, the button follows the flag.)
        let playing = player.currentItem == nil ? isPlaying : player.timeControlStatus != .paused
        if playing { pause() } else { resume() }
    }

    func resume() {
        guard let track = current else { return }
        // Playing again a song that had ended (end of the queue) is a new play.
        if playRow == nil { beginPlay(track) }
        // After an interruption the audio session may have been turned off.
        activateAudio()
        // Nothing loaded, or a stream that broke: "play" alone would show the song as playing, in silence.
        if session != nil, player.currentItem == nil || player.currentItem?.status == .failed {
            open(url(for: track), at: currentTime)
        }
        player.play()
        wantsToPlay = true
        isPlaying = true
        updateNowPlaying()
        watchPlayback()
    }

    func pause() {
        guard current != nil else { return }
        player.pause()
        savePlayProgress()
        wantsToPlay = false
        isPlaying = false
        updateNowPlaying()
    }

    func next() {
        if hasNext {
            playQueue.select(index + 1)
        } else if repeatMode == .all, !queue.isEmpty {
            playQueue.select(0)
        } else {
            return
        }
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

    /// The way to Jellyfin changed (at home, or away through Jade-Server): the song being streamed is opened
    /// again on the new address, at the same point. Before this, a song loaded at launch kept the home
    /// address and stayed silent away from home.
    func changeSession(_ newSession: JellyfinSession) {
        guard session != nil, session != newSession else { return }
        session = newSession
        guard let track = current, !isLocal else { return }
        let playing = wantsToPlay
        open(JellyfinURLs.audioStream(session: newSession, deviceId: deviceId, itemId: track.id), at: player.currentTime().seconds)
        if playing {
            player.play()
            watchPlayback()
        }
        loadArtwork()
    }

    func stop() {
        endPlay(endedByUser: false)
        player.pause()
        player.replaceCurrentItem(with: nil)
        watchTask?.cancel()
        isStalled = false
        problem = nil
        playQueue = PlayQueue()
        wantsToPlay = false
        isPlaying = false
        currentTime = 0
        duration = 0
        currentAlbum = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Internals

    private func loadCurrent(autoplay: Bool) {
        guard let track = current, session != nil else { return }
        // Moving to another song closes the play of the one before (a skip if it lasted under 30 seconds).
        endPlay(endedByUser: true)
        activateAudio()
        open(url(for: track), at: 0)
        currentTime = 0
        duration = track.durationSeconds ?? 0
        currentAlbum = track.albumId.flatMap { try? database?.album(id: $0) }
        currentLiked = ((try? database?.track(id: track.id)) ?? track).isFavorite
        if autoplay {
            player.play()
            wantsToPlay = true
            isPlaying = true
            watchPlayback()
        }
        updateNowPlaying()
        loadArtwork()
        beginPlay(track)
        if shuffleMode == .smart, upcomingSuggestions < 2 { onNeedSuggestions() }
    }

    private func activateAudio() {
        // The category too, not only at the first song: without it the silent switch mutes the music.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// The downloaded file when there is one, else the stream.
    private func url(for track: TrackRecord) -> URL? {
        let local = localFile(track.id)
        isLocal = local != nil
        return local ?? session.map { JellyfinURLs.audioStream(session: $0, deviceId: deviceId, itemId: track.id) }
    }

    private func open(_ url: URL?, at position: Double) {
        guard let url else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        if position.isFinite, position > 1 { player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) }
    }

    /// Looks every second whether the song is really going on. AVPlayer says "waiting" both for a slow
    /// network and for a stream that will never start, and the button would show "playing" in silence.
    /// After ten seconds with nothing arriving (or at once, on an error) the song is opened again as the
    /// original file, the same one guests of a Jam receive.
    private func watchPlayback() {
        watchTask?.cancel()
        reopenings = 0
        isStalled = false
        problem = nil
        watchTask = Task { [weak self] in
            var lastTime = -1.0
            var lastBuffered = -1.0
            var silent = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                guard self.wantsToPlay, let item = self.player.currentItem else { silent = 0; continue }
                let failed = item.status == .failed
                if !failed, self.player.timeControlStatus == .paused { silent = 0; continue }
                let time = self.player.currentTime().seconds
                let buffered = item.loadedTimeRanges.last.map { $0.timeRangeValue.end.seconds } ?? 0
                if !failed, time != lastTime {
                    if self.isStalled { self.isStalled = false }
                    if self.problem != nil { self.problem = nil }
                    silent = 0
                } else {
                    silent = buffered > lastBuffered && !failed ? 0 : silent + 1
                    if !self.isStalled { self.isStalled = true }
                }
                lastTime = time
                lastBuffered = buffered
                if failed || silent >= 10 {
                    silent = 0
                    lastBuffered = -1
                    guard self.reopen(after: item) else { return }
                }
            }
        }
    }

    /// Tries the song again from where it was. False when there is nothing left to wait for.
    private func reopen(after item: AVPlayerItem) -> Bool {
        guard let track = current, let session, reopenings < 2 else {
            problem = item.error?.localizedDescription ?? String(localized: "La musica non arriva: controlla la connessione.")
            // A broken stream doesn't come back by itself: the button goes back to "play", which tries again.
            guard item.status == .failed else { return true }
            wantsToPlay = false
            isPlaying = false
            isStalled = false
            updateNowPlaying()
            return false
        }
        // Opening the song again takes the time back to zero for a moment: the point is kept from the first try.
        if reopenings == 0 { reopenPosition = currentTime }
        reopenings += 1
        isLocal = false
        activateAudio()
        open(JellyfinURLs.staticAudio(session: session, itemId: track.id), at: reopenPosition)
        player.play()
        return true
    }

    private func trackEnded() {
        endPlay(endedByUser: false)
        if repeatMode == .one {
            // The same song again, counted as a new play.
            loadCurrent(autoplay: true)
        } else if canGoNext {
            next()
        } else {
            wantsToPlay = false
            isPlaying = false
            seek(to: 0)
        }
    }

    // MARK: - Plays

    /// Where the current queue comes from ("mix:<id>"), saved with each play. Set by `AppModel.play`.
    var playContext: String?

    private func beginPlay(_ track: TrackRecord) {
        guard let database else { return }
        let id = track.id
        let duration = track.durationSeconds
        let context = playContext
        listened = 0
        listenedSaved = 0
        lastTick = nil
        playRow = Task { try? await database.startPlay(trackId: id, durationSeconds: duration, context: context) }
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
            Task { @MainActor in if let self, !self.remoteOverride(.play) { self.resume() } }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if let self, !self.remoteOverride(.pause) { self.pause() } }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if let self, !self.remoteOverride(.toggle) { self.togglePlayPause() } }
            return .success
        }
        center.nextTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if let self, !self.remoteOverride(.skip) { self.next() } }
            return .success
        }
        center.previousTrackCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if let self, !self.remoteOverride(.skip) { self.previous() } }
            return .success
        }
        // The heart on the lock screen and in Control Center, as other music apps have.
        center.likeCommand.localizedTitle = String(localized: "Mi piace")
        center.likeCommand.localizedShortTitle = String(localized: "Mi piace")
        center.likeCommand.isEnabled = true
        center.likeCommand.isActive = currentLiked
        center.likeCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in self?.onToggleLike() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in if let self, !self.remoteOverride(.skip) { self.seek(to: position) } }
            return .success
        }
    }
}
