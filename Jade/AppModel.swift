import BackgroundTasks
import Foundation
import Network
import Observation
import UIKit
import JadeCore
import JadeJam
import JadeServerKit
import JellyfinKit

/// App-wide state: the signed-in session, the local database and the background sync.
/// The UI reads the library only from the database; sync failures never block it.
@Observable @MainActor
final class AppModel {
    /// One model for the whole app: the screens and Siri (which can start Jade in the background) share it.
    static let shared = AppModel()

    enum Phase {
        case starting
        case signedOut
        case signedIn(AppDatabase)
        case failed(String)
    }

    private(set) var phase: Phase = .starting
    /// No network (airplane mode) or the server can't be reached: the app shows what is on the device.
    var isOffline: Bool { !hasNetwork || serverUnreachable }
    private(set) var hasNetwork = true
    /// On mobile data, a hotspot or in Low Data Mode: covers nobody is looking at wait for Wi-Fi.
    @ObservationIgnored private var networkIsMetered = true
    private var serverUnreachable = false
    private(set) var isSyncing = false
    private(set) var syncProgress: SyncProgress?
    /// Full walk or only what changed; nil while Jade is still asking Jellyfin which one is needed.
    private(set) var syncKind: SyncKind?
    /// The session in use: the saved one at home, or the same one with the bridge's local address
    /// away from home (see `checkRoute`). Everything that talks to Jellyfin reads this one.
    private(set) var session: JellyfinSession?
    /// The saved session, with Jellyfin's real address.
    private var homeSession: JellyfinSession?
    /// Jellyfin's address at home, for Impostazioni (the session may hold the bridge's local one).
    var homeServerAddress: String? {
        homeSession.flatMap { url in
            if url.homeIsUnknown { return nil }
            let host = url.baseURL.host() ?? url.baseURL.absoluteString
            return url.baseURL.port.map { "\(host):\($0)" } ?? host
        }
    }
    /// Signed in from away: Jade does not know yet where Jellyfin is at home (it looks when on Wi-Fi).
    /// Signed in from away: Jellyfin's home address is not known yet (only the bridge reaches it).
    var homeIsUnknown: Bool { homeSession?.homeIsUnknown == true }
    /// "Fuori casa": Jellyfin through Jade-Server's iroh bridge when home does not answer.
    let bridge = BridgeModel()
    @ObservationIgnored private var routeTask: Task<Void, Never>?

    let player = PlayerModel()
    let downloads = DownloadManager()
    /// Covers and artist photos, kept on the device.
    let covers = CoverLibrary()
    /// The optional Jade-Server (album requests). The app works the same without it.
    let jadeServer = JadeServerModel()

    /// A page to open in the current tab, asked for from outside it (player, song menus).
    var pendingRoute: AppRoute?

    /// "Ascolta insieme": this phone as the room's host, or as a guest in someone else's room.
    let jamHost = JamHostModel()
    let jamGuest = JamGuestModel()
    /// The "Entra con un invito" sheet, from a jade://jam link (QR) or from the welcome screen.
    var jamJoin: JamJoinRequest?
    /// Asked to play own music while a guest in a Jam: the app asks whether to leave it first.
    var asksToLeaveJam = false
    /// The Jade-Server pairing guide: after the first sign-in, or opened from a jade://pair link.
    var showsServerSetup = false
    /// The guide opens at "Come si installa" (from a greyed-out page).
    var serverSetupInstall = false
    var pendingPairInvite: JadeBridge.PairInvite?

    /// The local library while signed in.
    var database: AppDatabase? {
        if case .signedIn(let database) = phase { return database }
        return nil
    }

    private let sessionStore = SessionStore(secrets: KeychainSecretStore())
    private let transport = URLSessionTransport()
    private var syncTask: Task<Void, Never>?
    /// The system's progress card for an "Aggiorna libreria" that goes on in the background (iOS 26).
    private var continuedTask: BGContinuedProcessingTask?
    /// A few more seconds when the app leaves the screen in the middle of any sync.
    private var backgroundTime: UIBackgroundTaskIdentifier = .invalid
    /// Must match the wildcard in Info.plist (BGTaskSchedulerPermittedIdentifiers).
    private static let syncTaskPrefix = "me.paluello.jade.sync."

    let identity: ClientIdentity = {
        let key = "jade.deviceId"
        let deviceId = UserDefaults.standard.string(forKey: key) ?? {
            let id = UUID().uuidString
            UserDefaults.standard.set(id, forKey: key)
            return id
        }()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        return ClientIdentity(deviceName: UIDevice.current.model, deviceId: deviceId, appVersion: version)
    }()

    /// `-JadeDemo` launch argument: a sample library, no server. For screenshots.
    static let isDemo = ProcessInfo.processInfo.arguments.contains("-JadeDemo")
    /// `-JadeDemoOffline`: the demo behaves as in airplane mode (screenshots of offline listening).
    static let demoOffline = isDemo && ProcessInfo.processInfo.arguments.contains("-JadeDemoOffline")

    /// `-JadeDemoAway`: the demo is outside home, with the music coming through Jade-Server (screenshots).
    static let demoAway = isDemo && ProcessInfo.processInfo.arguments.contains("-JadeDemoAway")
    /// The path the demo shows when it is outside home.
    static let demoPath = BridgePath(isRelay: false, rttMs: 38)

    /// `-JadeDemoOnboarding <step>`: the demo opens the first run instead of the library (see `LoginView`).
    static let demoOnboarding: String? = {
        let args = ProcessInfo.processInfo.arguments
        guard isDemo, let i = args.firstIndex(of: "-JadeDemoOnboarding"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    @ObservationIgnored private let pathMonitor = NWPathMonitor()

    private func watchNetwork() {
        if Self.demoOffline {
            hasNetwork = false
            return
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            let metered = path.isExpensive || path.isConstrained
            Task { @MainActor in
                guard let self else { return }
                let leftMetered = self.networkIsMetered && !metered
                self.networkIsMetered = metered
                if available, leftMetered { self.fillCovers() }
                // Any change of network (home Wi-Fi joined or left) may change the way to Jellyfin.
                if available { self.lastHomeSearch = nil; self.checkRoute() }
                guard self.hasNetwork != available else { return }
                self.hasNetwork = available
                if available { self.serverUnreachable = false; self.syncInBackground(); self.reportPlays() }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "jade.network"))
    }

    /// Extra states of the demo, picked with launch arguments, for the screenshots of the website.
    private func prepareDemo(_ database: AppDatabase) async {
        let args = ProcessInfo.processInfo.arguments
        // The song playing (Vento Basso, fifth track) with or without the heart.
        try? await database.setFavorite(trackId: "demo-t-19", args.contains("-JadeDemoLiked"))
        // Lyrics kept on the device, so search finds a line ("treno") inside them.
        try? await database.saveLyrics(Self.demoLyrics(around: 0), trackId: "demo-t-27")
        // `-JadeDemoDownloads` (or offline): two albums on the phone, a third coming down.
        if args.contains("-JadeDemoDownloads") || Self.demoOffline {
            let done = ((try? database.tracks(ofAlbum: "demo-al-smiths")) ?? []) + ((try? database.tracks(ofAlbum: "demo-al-caparezza")) ?? [])
            let coming = (try? database.tracks(ofAlbum: "demo-al-bigthief")) ?? []
            try? await database.enqueueDownloads(trackIds: done.map(\.id) + (Self.demoOffline ? [] : coming.map(\.id)))
            for track in done { try? await database.markDownloaded(trackId: track.id, fileName: "demo", bytes: 9_400_000) }
            if !Self.demoOffline, let first = coming.first?.id { try? await database.markDownloaded(trackId: first, fileName: "demo", bytes: 9_400_000) }
            downloads.startDemo(database: database, progress: Dictionary(uniqueKeysWithValues: coming.dropFirst().prefix(1).map { ($0.id, 0.62) }))
        }
    }

    @ObservationIgnored private var startTask: Task<Void, Never>?

    /// Starts once, whoever asks first: the window, or Siri when Jade is not open yet.
    func ensureStarted() async {
        if startTask == nil { startTask = Task {
            await start()
            // A jade://pair link that opened Jade from closed, already signed in: the guide opens now.
            if pendingPairInvite != nil, case .signedIn = phase { showsServerSetup = true }
        } }
        await startTask?.value
    }

    private func start() async {
        guard case .starting = phase else { return }
        jamHost.attach(self)
        player.remoteOverride = { [weak self] in self?.jamGuest.handleRemote($0) ?? false }
        watchNetwork()
        covers.session = { [weak self] in self.flatMap { $0.isOffline ? nil : $0.session } }
        covers.mayFill = { [weak self] in self.map { !$0.networkIsMetered } ?? false }
        player.coverImage = { [covers] in await covers.best(CoverRef(itemId: $0.id, tag: $0.imageTag), pixels: 600) }
        downloads.onDownload = { [weak self] in self?.keepDownloadedCovers() }
        jadeServer.start(session: { [weak self] in self?.session })
        jadeServer.reopenBridge = { [weak self] in await self?.reopenBridge() }
        if Self.demoOnboarding != nil {
            phase = .signedOut
            return
        }
        if Self.isDemo {
            do {
                let database = try AppDatabase.inMemory()
                try await database.seedDemoLibrary()
                session = JellyfinSession(baseURL: URL(string: "https://demo.invalid")!, serverId: "demo", userId: "demo",
                                          userName: "mattia", accessToken: "demo")
                phase = .signedIn(database)
                await prepareDemo(database)
                jellyfinViaBridge = Self.demoAway
                // Something is always playing in the demo, so the mini player is not empty.
                if let tracks = try? database.tracks(ofAlbum: "demo-al-bigthief") {
                    player.showPreview(tracks, at: 4, album: try? database.album(id: "demo-al-bigthief"))
                    // With -jade.shuffle on|smart the queue looks as the mode leaves it (screenshots).
                    let more = ((try? database.tracks(ofAlbum: "demo-al-smiths")) ?? []).prefix(3)
                        + ((try? database.tracks(ofAlbum: "demo-al-jannacci")) ?? []).prefix(1)
                    let picks = ((try? database.tracks(ofAlbum: "demo-al-brunori")) ?? []).prefix(2)
                        + ((try? database.tracks(ofAlbum: "demo-al-caparezza")) ?? []).prefix(1)
                    player.showDemoQueue(adding: Array(more), suggestions: Array(picks))
                    showDemoJam()
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
            return
        }
        do {
            if let saved = try sessionStore.load() {
                session = saved
                homeSession = saved
                let database = try await Self.openDatabase(for: saved)
                phase = .signedIn(database)
                downloads.start(database: database, session: saved)
                // Plays left open when the app was closed mid-song: close them before anything plays.
                try? await database.closeOpenPlays()
                syncInBackground()
                reportPlays()
                Task {
                    // A new install with the server on the same network pairs by itself, as before.
                    await jadeServer.connectIfFound()
                    checkRoute()
                }
            } else {
                phase = .signedOut
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Checks that a Jellyfin server answers at `address`; returns its name.
    func checkServer(address: String) async throws -> String {
        let (_, info) = try await JellyfinClient.connect(input: address, identity: identity, transport: transport)
        return info.serverName
    }

    /// Connects, signs in and stores the session. Throws `JellyfinError` for the login form to show.
    func signIn(address: String, username: String, password: String) async throws {
        if awayInfo != nil {
            // Started with Jade-Server, then chose the address instead.
            awayInfo = nil
            await bridge.close()
        }
        let (client, _) = try await JellyfinClient.connect(input: address, identity: identity, transport: transport)
        let newSession = try await client.authenticate(username: username, password: password)
        try sessionStore.save(newSession)
        session = newSession
        homeSession = newSession
        let database = try await Self.openDatabase(for: newSession)
        phase = .signedIn(database)
        downloads.start(database: database, session: newSession)
        syncInBackground()
        // "Hai un Jade-Server?": the pairing guide right after the first sign-in.
        if !jadeServer.isConnected { showsServerSetup = true } else { checkRoute() }
    }

    /// Signs out at once (the login screen shows right away), then cleans up: stops the sync,
    /// deletes the downloaded files and erases the library. Nothing heavy runs on the main thread.
    func signOut() async {
        await jamHost.close()
        routeTask?.cancel()
        routeTask = nil
        retryTask?.cancel()
        await bridge.close()
        jadeServer.useBridge(nil)
        jellyfinViaBridge = false
        homeSession = nil
        player.stop()
        let running = syncTask
        running?.cancel()
        let lyricsRunning = lyricsTask
        lyricsRunning?.cancel()
        let database = self.database
        try? sessionStore.clear()
        jadeServer.disconnect()
        session = nil
        serverUnreachable = false
        lyricsCache = [:]
        UserDefaults.standard.removeObject(forKey: "jadeserver.lyricsChangesUntil")
        phase = .signedOut
        await downloads.reset()
        await covers.reset()
        await running?.value
        await lyricsRunning?.value
        lyricsCount = 0
        if let database {
            // If this fails, `claim(owner:)` at the next sign-in still erases what is left.
            try? await database.eraseLibrary()
        }
    }

    /// Jellyfin profile picture of the signed-in user.
    var avatarURL: URL? {
        guard let session else { return nil }
        return JellyfinURLs.userImage(session: session, maxWidth: 200)
    }

    /// Looks for Jellyfin servers on the Wi-Fi network.
    func discoverServers() async -> [DiscoveredServer] {
        var hosts = ["jellyfin.local"]
        if let (ip, mask) = LocalNetwork.wifiAddress() { hosts += ServerDiscovery.subnetHosts(ip: ip, netmask: mask) }
        return await ServerDiscovery.discover(hosts: hosts, identity: identity, transport: transport)
    }

    /// Brings the missing covers onto the device, on Wi-Fi. `synced`: right after the library was read.
    private func fillCovers(synced: Bool = false) {
        guard !Self.isDemo, let database, !isOffline else { return }
        covers.fill(from: database, synced: synced)
    }

    /// The covers of the downloaded albums, with the same Wi-Fi rule as the songs.
    private func keepDownloadedCovers() {
        guard !Self.isDemo, let database else { return }
        let downloads = self.downloads
        Task {
            covers.keep(albums: (try? await database.downloadedCoverRefs()) ?? [], allowed: { !downloads.waitsForWiFi })
        }
    }

    /// Offline, only songs on the device can play: the others are skipped. `context` ("mix:<id>") goes with
    /// every play of this queue to Jade-Server, until something else is played.
    func play(_ tracks: [TrackRecord], startAt index: Int = 0, shuffled: Bool = false, context: String? = nil) {
        guard configurePlayer() else { return }
        player.playContext = context
        var list = tracks
        var start = index
        if isOffline {
            let chosen = tracks.indices.contains(index) ? tracks[index].id : nil
            list = tracks.filter(isPlayable)
            start = chosen.flatMap { id in list.firstIndex { $0.id == id } } ?? 0
        }
        guard !list.isEmpty else { return }
        // "Casuale" turns shuffle on, as on Spotify; the player then shuffles the rest.
        if shuffled, player.shuffleMode == .off { player.setShuffle(.on) }
        player.play(list, startAt: shuffled ? Int.random(in: list.indices) : start)
    }

    func isPlayable(_ track: TrackRecord) -> Bool {
        !isOffline || downloads.states[track.id] == .done
    }

    func playNext(_ tracks: [TrackRecord]) {
        guard configurePlayer() else { return }
        player.playNext(tracks.filter(isPlayable))
    }

    func addToQueue(_ tracks: [TrackRecord]) {
        guard configurePlayer() else { return }
        player.addToQueue(tracks.filter(isPlayable))
    }

    /// `-JadeDemoJam host|guest`: the demo is in a Jam, on either side (screenshots).
    private func showDemoJam() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-JadeDemoJam"), i + 1 < args.count else { return }
        if args[i + 1] == "host" { jamHost.showDemo(); return }
        let queue = Array(player.queue.dropFirst(player.index))
        jamGuest.showDemo(JamRoomState(
            hostName: "Mattia",
            queue: queue.map {
                JamTrack(id: $0.id, name: $0.name, artist: $0.artistNames ?? $0.albumArtistName, album: nil,
                         albumId: $0.albumId, durationSeconds: $0.durationSeconds, container: $0.container)
            },
            currentIndex: 0, isPlaying: true, positionSeconds: player.currentTime, hostTimeMs: JamNetwork.nowMs(),
            addedBy: queue.indices.map { $0 == 2 ? "Giulia" : ($0 == 4 ? "Tommaso" : nil) },
            guests: [JamGuest(id: "g1", name: "Giulia"), JamGuest(id: "g2", name: "Tommaso")]
        ))
    }

    private func configurePlayer() -> Bool {
        // Two musics at once make no sense: own songs start only after leaving the Jam.
        if jamGuest.isActive { asksToLeaveJam = true; return false }
        guard let session, let database else { return false }
        let downloads = self.downloads
        player.configure(session: session, deviceId: identity.deviceId, database: database,
                         localFile: { downloads.localURL(for: $0) })
        player.onPlayFinished = { [weak self] in self?.reportPlays() }
        player.onNeedSuggestions = { [weak self] in self?.refillSmartShuffle() }
        player.onToggleLike = { [weak self] in
            guard let self, let track = player.current else { return }
            Task { await self.toggleFavorite(track) }
        }
        return true
    }

    @ObservationIgnored private var lyricsCache: [String: Lyrics?] = [:]

    /// Invented lines for the demo player (screenshots), every 8 seconds, with the third line playing now.
    private static func demoLyrics(around now: Double) -> Lyrics { Lyrics(lines: [
        "Accendo la radio sul treno del mattino", "fuori i campi corrono veloci", "ho in tasca una canzone",
        "che non so ancora cantare", "ma la conosco a memoria", "come la strada di casa",
        "le cuffie e il finestrino", "il mondo resta indietro", "e io resto qui con te",
        "la stessa nota, ancora", "fino all'ultima fermata", "fino all'ultima fermata",
        "poi scendo e la canticchio", "a chi passa per la piazza", "nessuno sa le parole",
        "ma tutti tengono il tempo",
    ].enumerated().map { Lyrics.Line(text: $1, start: max(0, now + Double($0 - 2) * 8)) }, isSynced: true) }

    /// Lyrics from Jellyfin, kept in memory for the session. Nil when there are none or offline.
    func lyrics(for track: TrackRecord?) async -> Lyrics? {
        guard let track, let session else { return nil }
        if Self.isDemo { return Self.demoLyrics(around: player.currentTime) }
        if let cached = lyricsCache[track.id] { return cached }
        // Lyrics already on the device show at once, also offline.
        if let stored = try? database?.storedLyrics(trackId: track.id), let lyrics = stored {
            lyricsCache[track.id] = lyrics
            return lyrics
        }
        guard !isOffline else { return nil }
        let client = JellyfinClient(session: session, identity: identity, transport: transport)
        do {
            let value = try await client.lyrics(itemId: track.id)
            lyricsCache[track.id] = value
            try? await database?.saveLyrics(value, trackId: track.id)
            return value
        } catch {
            return nil
        }
    }

    func openAlbum(of track: TrackRecord) {
        guard let id = track.albumId, let album = try? database?.album(id: id) else { return }
        pendingRoute = .album(album)
    }

    func openArtist(of track: TrackRecord) {
        guard let artist = try? database?.artist(forTrack: track.id) else { return }
        pendingRoute = .artist(artist)
    }

    /// Likes or unlikes a song on Jellyfin, then locally. Offline, the local change waits for the next full sync.
    func toggleFavorite(_ track: TrackRecord) async {
        guard let session, let database else { return }
        let newValue = !((try? database.track(id: track.id))?.isFavorite ?? track.isFavorite)
        try? await database.setFavorite(trackId: track.id, newValue)
        if player.current?.id == track.id { player.currentLiked = newValue }
        let client = JellyfinClient(session: session, identity: identity, transport: transport)
        do {
            try await client.setFavorite(userId: session.userId, itemId: track.id, isFavorite: newValue)
        } catch {
            try? await database.setFavorite(trackId: track.id, !newValue)
            if player.current?.id == track.id { player.currentLiked = !newValue }
        }
    }

    // MARK: - Connection (home, away through Jade-Server, offline)

    /// How Jellyfin is reached: directly when it answers (automatic), or always through Jade-Server.
    enum JellyfinRoute: String, CaseIterable, Identifiable {
        case automatic, bridge
        var id: String { rawValue }
    }

    static let routeKey = "jade.connection.route"
    var jellyfinRoute: JellyfinRoute = JellyfinRoute(rawValue: UserDefaults.standard.string(forKey: AppModel.routeKey) ?? "") ?? .automatic {
        didSet {
            UserDefaults.standard.set(jellyfinRoute.rawValue, forKey: Self.routeKey)
            checkRoute()
        }
    }

    /// Jellyfin is reached through Jade-Server's bridge right now.
    private(set) var jellyfinViaBridge = false
    /// A route check is running (the "Mi collego…" state).
    var isCheckingRoute: Bool { routeTask != nil }

    /// What Impostazioni shows at the top: one of seven states.
    enum ConnectionState: Equatable {
        case home
        case awayDirect(Int)
        case awayRelay(Int)
        case connecting
        case homeUnreachable
        case offline
        case homeOnly
    }

    var connection: ConnectionState {
        if Self.isDemo { return Self.demoAway ? .awayDirect(Self.demoPath.rttMs) : .home }
        if !hasNetwork { return .offline }
        let paired = jadeServer.bridgeInfo != nil
        if jellyfinViaBridge, !serverUnreachable {
            if let path = bridge.path { return path.isRelay ? .awayRelay(path.rttMs) : .awayDirect(path.rttMs) }
            return .connecting
        }
        if serverUnreachable { return isCheckingRoute || bridge.state == .connecting ? .connecting : (paired ? .homeUnreachable : .offline) }
        if isCheckingRoute && session == nil { return .connecting }
        return paired ? .home : .homeOnly
    }

    /// Picks the way to Jellyfin and keeps the link to Jade-Server open. Runs at launch, when the network
    /// changes, when the app comes back and when a sync can't reach the server. Starts a sync when the way changes.
    func checkRoute() {
        guard !Self.isDemo, routeTask == nil, homeSession != nil else { return }
        routeTask = Task {
            await updateRoute()
            // Signed in from away: once on a Wi-Fi, look for Jellyfin's home address, then use it.
            if let home = homeSession, home.homeIsUnknown, await findHome(home) {
                await updateRoute()
            }
            guard !Task.isCancelled else { return }
            routeDownloads()
            routeTask = nil
            scheduleRetryIfNeeded()
        }
    }

    /// Downloads take the same way as the music.
    private func routeDownloads() {
        downloads.route(through: jellyfinViaBridge && bridge.isOpen ? session : nil)
    }

    @ObservationIgnored private var retryTask: Task<Void, Never>?

    /// "Casa non risponde": tries again every minute while the app is open.
    private func scheduleRetryIfNeeded() {
        retryTask?.cancel()
        guard hasNetwork, serverUnreachable else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.serverUnreachable = false
            self?.syncInBackground()
        }
    }

    /// Whether the direct way was found while the bridge was opening.
    @MainActor private final class DirectSearch { var found = false }

    /// The way to Jade-Server. Directly first: on the home network, or through a VPN such as Tailscale, it needs
    /// nothing else to work. The iroh bridge opens at the same time, for when nothing answers directly and for
    /// Jellyfin. Returns as soon as there is a way; the bridge may still be opening (`bridge.settled()`).
    private func routeJadeServer(_ info: BridgeInfo, home: JellyfinSession, serverHome: URL) async -> URL? {
        let search = DirectSearch()
        let throughBridge = Task { () -> URL? in
            guard await bridge.open(info, jellyfin: home.baseURL, server: serverHome), jadeServer.bridgeInfo == info,
                  let url = bridge.serverURL else { return nil }
            // Ready before the direct way has answered: used meanwhile, so nobody waits away from home.
            if !search.found { jadeServer.useBridge(url) }
            return url
        }
        let direct = await jadeServer.findDirect(info, saved: serverHome, jellyfin: home.homeIsUnknown ? nil : home.baseURL)
        guard jadeServer.bridgeInfo == info else { return nil }
        if let direct, direct.proven {
            search.found = true
            jadeServer.useBridge(direct.url, direct: true)
            return direct.url
        }
        if let url = await throughBridge.value { return url }
        guard jadeServer.bridgeInfo == info else { return nil }
        // A server before 1.8.4 can't prove who it is: only if there is no other way, as in Jade 1.9.1.
        jadeServer.useBridge(direct?.url, direct: true)
        return direct?.url
    }

    private func updateRoute() async {
        guard hasNetwork, let home = homeSession else { return }
        if let info = jadeServer.bridgeInfo, let serverHome = jadeServer.link?.baseURL {
            _ = await routeJadeServer(info, home: home, serverHome: serverHome)
        }
        if jellyfinRoute == .bridge { await bridge.settled() }
        let viaBridge: Bool
        if jellyfinRoute == .bridge, bridge.isOpen {
            viaBridge = true
        } else if !home.homeIsUnknown, await Self.answers(home.baseURL) {
            viaBridge = false
        } else {
            await bridge.settled()
            guard bridge.isOpen else { return }
            viaBridge = true
        }
        let target = viaBridge ? bridge.jellyfinURL ?? home.baseURL : home.baseURL
        guard session?.baseURL != target || jellyfinViaBridge != viaBridge || serverUnreachable else { return }
        jellyfinViaBridge = viaBridge
        let newSession = JellyfinSession(baseURL: target, serverId: home.serverId, userId: home.userId,
                                         userName: home.userName, accessToken: home.accessToken)
        session = newSession
        player.changeSession(newSession)
        serverUnreachable = false
        syncInBackground()
        reportPlays()
        Task { await jadeServer.refreshSummary() }
    }

    /// A call to Jade-Server found nobody: looks for the way again, opens the bridge if it was dead, and returns the
    /// address to try once more. Jellyfin answering directly (at home, or through a VPN) says nothing about the bridge.
    private func reopenBridge() async -> URL? {
        guard hasNetwork, let info = jadeServer.bridgeInfo, let home = homeSession, let serverHome = jadeServer.link?.baseURL else { return nil }
        let before = bridge.serverURL
        guard let url = await routeJadeServer(info, home: home, serverHome: serverHome) else { return nil }
        // A new tunnel has new local addresses: Jellyfin and the downloads must follow it.
        Task {
            await bridge.settled()
            if bridge.isOpen, bridge.serverURL != before { checkRoute() }
        }
        return url
    }

    // MARK: - Pairing Jade-Server

    /// "Abbina": the Jade-Server found on the home network. Signs in with the Jellyfin access,
    /// receives the bridge, then talks to it only through iroh.
    func pairJadeServer(at url: URL) async throws {
        try await jadeServer.connect(to: url)
        routeTask?.cancel()
        routeTask = nil
        await updateRoute()
        routeDownloads()
    }

    /// The QR or the pasted code from the server's /pair page: works from any network.
    func pairJadeServer(with invite: JadeBridge.PairInvite) async throws {
        guard let home = homeSession else { throw JadeServerError.unauthorized }
        let token = try await BridgeTunnel.pair(invite)
        let info = BridgeInfo(status: "online", ticket: invite.ticket, token: token, alpn: "jade/bridge/1", endpointId: nil)
        // There is no address to keep: a stand-in, as every call goes through iroh.
        let serverHome = URL(string: "http://jade-server.iroh")!
        guard await bridge.open(info, jellyfin: home.baseURL, server: serverHome), let local = bridge.serverURL else {
            throw JadeServerError.unreachable
        }
        jadeServer.saveBridge(info)
        jadeServer.useBridge(local)
        try await jadeServer.connect(to: local, home: serverHome)
        routeTask?.cancel()
        routeTask = nil
        await updateRoute()
        routeDownloads()
    }

    // MARK: - Signing in from away

    /// The first sign-in through Jade-Server's bridge, with the QR or code of its /pair page: works from any
    /// network, as Jade-Server already reaches Jellyfin. The bridge stays open for the sign-in that follows.
    @ObservationIgnored private var awayInfo: BridgeInfo?
    private static let serverStandIn = URL(string: "http://jade-server.iroh")!

    /// Pairs with the one-time code and opens the bridge; returns Jellyfin's name for the sign-in page.
    func startAwaySignIn(with invite: JadeBridge.PairInvite) async throws -> String {
        let token = try await BridgeTunnel.pair(invite)
        let info = BridgeInfo(status: "online", ticket: invite.ticket, token: token, alpn: "jade/bridge/1", endpointId: nil)
        guard await bridge.open(info, jellyfin: JellyfinSession.awayStandIn, server: Self.serverStandIn),
              let jellyfin = bridge.jellyfinURL else {
            throw JadeServerError.unreachable
        }
        awayInfo = info
        let server = try await JellyfinClient(baseURL: jellyfin, identity: identity, transport: transport).publicInfo(timeout: 15)
        guard JellyfinClient.isSupported(version: server.version) else { throw JellyfinError.unsupportedVersion(server.version) }
        return server.serverName
    }

    /// Signs in to Jellyfin through the bridge opened by `startAwaySignIn`, and keeps Jade-Server paired.
    func signInAway(username: String, password: String) async throws {
        guard let info = awayInfo, let jellyfin = bridge.jellyfinURL, let serverLocal = bridge.serverURL else {
            throw JellyfinError.serverUnreachable
        }
        let client = JellyfinClient(baseURL: jellyfin, identity: identity, transport: transport)
        let throughBridge = try await client.authenticate(username: username, password: password)
        // The bridge's address changes at every launch: what is saved is a stand-in, replaced by the real
        // home address once Jade finds it.
        let home = throughBridge.with(baseURL: JellyfinSession.awayStandIn)
        try sessionStore.save(home)
        homeSession = home
        session = throughBridge
        jellyfinViaBridge = true
        awayInfo = nil
        let database = try await Self.openDatabase(for: home)
        phase = .signedIn(database)
        downloads.start(database: database, session: home)
        jadeServer.saveBridge(info)
        jadeServer.useBridge(serverLocal)
        try? await jadeServer.connect(to: serverLocal, home: Self.serverStandIn)
        syncInBackground()
        reportPlays()
        checkRoute()
    }

    @ObservationIgnored private var lastHomeSearch: Date?

    /// Looks for Jellyfin on the home network: first where Jellyfin says it is, then on the Wi-Fi.
    /// Only the same server (same id) counts. At most once every ten minutes on the same network.
    private func findHome(_ home: JellyfinSession) async -> Bool {
        guard LocalNetwork.wifiAddress() != nil else { return false }
        if let last = lastHomeSearch, Date().timeIntervalSince(last) < 600 { return false }
        lastHomeSearch = Date()
        if let jellyfin = bridge.jellyfinURL,
           let info = try? await JellyfinClient(baseURL: jellyfin, identity: identity, transport: transport).publicInfo(timeout: 5),
           let local = info.localAddress, let url = URL(string: local),
           await isHome(url, serverId: home.serverId) {
            adoptHome(url)
            return true
        }
        for server in await discoverServers() where server.id == home.serverId {
            if let url = URL(string: server.address) {
                adoptHome(url)
                return true
            }
        }
        return false
    }

    private func isHome(_ url: URL, serverId: String) async -> Bool {
        let info = try? await JellyfinClient(baseURL: url, identity: identity, transport: transport).publicInfo(timeout: 3)
        return info?.id == serverId
    }

    private func adoptHome(_ url: URL) {
        guard let home = homeSession, case .signedIn(let database) = phase else { return }
        let found = home.with(baseURL: url)
        try? sessionStore.save(found)
        homeSession = found
        downloads.start(database: database, session: found)
    }

    /// Impostazioni › Connessione: Jellyfin's home address typed by hand, when Jade can't find it.
    func setHomeAddress(_ input: String) async throws {
        guard let home = homeSession else { return }
        for candidate in try ServerAddress.candidates(from: input) {
            guard let info = try? await JellyfinClient(baseURL: candidate, identity: identity, transport: transport).publicInfo(timeout: 5) else { continue }
            guard info.id == home.serverId else { throw JellyfinError.otherServer }
            adoptHome(candidate)
            checkRoute()
            return
        }
        throw JellyfinError.serverUnreachable
    }

    func unpairJadeServer() async {
        jadeServer.disconnect()
        jadeServer.useBridge(nil)
        await bridge.close()
        jellyfinViaBridge = false
        downloads.route(through: nil)
        if let home = homeSession, session != home {
            session = home
            player.changeSession(home)
        }
        checkRoute()
    }

    /// Whether Jellyfin answers at its saved address within a few seconds.
    private static func answers(_ baseURL: URL) async -> Bool {
        var request = URLRequest(url: baseURL.appending(path: "System/Info/Public"))
        request.timeoutInterval = 4
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 4
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Starts a sync unless one is running. Never awaited by the UI.
    /// `full` walks the whole library (the "Aggiorna libreria" button); otherwise only what changed,
    /// switching to a full walk when the number of albums differs from Jellyfin's.
    /// `userInitiated` (the button) also asks iOS to keep going in the background, with its own progress card.
    func syncInBackground(full: Bool = false, userInitiated: Bool = false) {
        guard !Self.isDemo, hasNetwork, syncTask == nil, let session, case .signedIn(let database) = phase else { return }
        let client = JellyfinClient(session: session, identity: identity, transport: transport)
        let source = JellyfinLibrarySource(client: client, session: session)
        let sync = LibrarySync(db: database, source: source, onProgress: { [weak self] progress in
            Task { @MainActor in
                self?.syncProgress = progress
                self?.updateContinuedTask()
            }
        })
        isSyncing = true
        syncKind = full ? .full : nil
        syncProgress = nil
        beginBackgroundTime()
        syncTask = Task {
            var succeeded = false
            defer {
                isSyncing = false
                syncProgress = nil
                syncKind = nil
                syncTask = nil
                continuedTask?.setTaskCompleted(success: succeeded)
                continuedTask = nil
                endBackgroundTime()
                // Also after a sync that failed halfway: Jellyfin may still answer for the images.
                if !Task.isCancelled { fillCovers(synced: succeeded) }
            }
            do {
                let kind: SyncKind = full ? .full : try await sync.checkedKind()
                syncKind = kind
                updateContinuedTask()
                try await sync.run(kind)
                serverUnreachable = false
                succeeded = true
                // Playlists after the library, so their songs are already there.
                try? await PlaylistSync(db: database, source: JellyfinPlaylistSource(client: client, session: session)).run()
                indexLyricsInBackground(database: database, client: client)
                // Siri learns the names of new albums, artists and playlists.
                JadeShortcuts.updateAppShortcutParameters()
            } catch JellyfinError.serverUnreachable {
                serverUnreachable = true
                // Away from home? Try Jade-Server's bridge (runs once this task has ended).
                Task { @MainActor [weak self] in self?.checkRoute() }
            } catch JellyfinError.invalidCredentials {
                // Sign out from outside this task, once it has finished (see `signOut`).
                Task { @MainActor [weak self] in await self?.signOut() }
            } catch {
                // `timedOut` lands here too: the server is there, just slow, so not offline.
                // Other errors keep the local library as it is; the next launch retries
                // from the page where this one stopped.
            }
        }
        if userInitiated { startContinuedTask() }
    }

    /// What the sync is doing, in words: shown in Account and on the system's progress card.
    var syncHeadline: String {
        switch syncKind {
        case .full: String(localized: "Rileggo tutta la libreria")
        case .delta: String(localized: "Cerco le novità su Jellyfin")
        case nil: String(localized: "Mi collego a Jellyfin")
        }
    }

    var syncDetail: String {
        guard let progress = syncProgress else {
            return syncKind == nil ? String(localized: "Controllo cosa è cambiato") : String(localized: "Inizio dagli artisti")
        }
        let what = switch progress.kind {
        case .artist: String(localized: "Artisti")
        case .album: String(localized: "Album")
        case .track: String(localized: "Brani")
        }
        guard progress.total > 0 else { return String(localized: "\(what): niente di nuovo") }
        return String(localized: "\(what): \(progress.done.formatted()) di \(progress.total.formatted())")
    }

    /// Fits the toolbar of Home and Library: the step and how far the whole sync is.
    var syncShortLabel: String {
        guard let progress = syncProgress else { return syncKind == .full ? String(localized: "Libreria") : String(localized: "Novità") }
        let what = switch progress.kind {
        case .artist: String(localized: "Artisti")
        case .album: String(localized: "Album")
        case .track: String(localized: "Brani")
        }
        return "\(what) \(Int(((syncFraction ?? 0) * 100).rounded()))%"
    }

    /// 0...1 across the three steps (artists, albums, songs), nil before the first page.
    var syncFraction: Double? {
        guard let progress = syncProgress else { return nil }
        let step = Double(ItemKind.allCases.firstIndex(of: progress.kind) ?? 0)
        let inStep = progress.total > 0 ? Double(progress.done) / Double(progress.total) : 1
        return min(1, (step + inStep) / Double(ItemKind.allCases.count))
    }

    private func startContinuedTask() {
        let identifier = Self.syncTaskPrefix + UUID().uuidString
        // One handler per request: iOS refuses a single handler registered for the wildcard.
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask, let self, self.syncTask != nil else {
                    task.setTaskCompleted(success: true)
                    return
                }
                self.continuedTask = task
                task.progress.totalUnitCount = 100
                task.expirationHandler = { [weak self] in
                    Task { @MainActor in self?.syncTask?.cancel() }
                }
                self.updateContinuedTask()
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: syncHeadline, subtitle: syncDetail)
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    private func updateContinuedTask() {
        guard let task = continuedTask else { return }
        task.updateTitle(syncHeadline, subtitle: syncDetail)
        task.progress.completedUnitCount = Int64((syncFraction ?? 0) * 100)
    }

    private func beginBackgroundTime() {
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Libreria") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    enum RadioSeed {
        case track(TrackRecord)
        case album(AlbumRecord)
        case artist(ArtistRecord)
    }

    /// Plays a radio from a song, album or artist: Jade-Server's when connected (nearby artists, your
    /// taste), otherwise Jellyfin's Instant Mix (same genres). False when neither gives anything to play.
    @discardableResult
    func startRadio(_ seed: RadioSeed) async -> Bool {
        guard let session, let database, !isOffline else { return false }
        var tracks: [TrackRecord] = []
        if jadeServer.isConnected {
            let list: SuggestionList?
            switch seed {
            case .track(let track): list = try? await jadeServer.radio(trackId: track.id)
            case .album(let album): list = try? await jadeServer.radio(albumId: album.id)
            case .artist(let artist): list = try? await jadeServer.radio(artist: artist.name)
            }
            tracks = (try? database.tracks(ids: list?.tracks.map(\.trackId) ?? [])) ?? []
        }
        if tracks.count < 5 {
            let itemId: String
            switch seed {
            case .track(let track): itemId = track.id
            case .album(let album): itemId = album.id
            case .artist(let artist): itemId = artist.id
            }
            let client = JellyfinClient(session: session, identity: identity, transport: transport)
            if let page = try? await client.instantMix(userId: session.userId, itemId: itemId) {
                var mix = (try? database.tracks(ids: page.items.map(\.id))) ?? []
                if case .track(let track) = seed {
                    mix.removeAll { $0.id == track.id }
                    mix.insert(track, at: 0)
                }
                if mix.count > tracks.count { tracks = mix }
            }
        }
        guard !tracks.isEmpty else { return false }
        play(tracks)
        return true
    }

    @ObservationIgnored private var smartShuffleTask: Task<Void, Never>?

    /// Smart shuffle: songs close to the one playing, from your library. Jade-Server's radio when
    /// connected, else Jellyfin's Instant Mix. One request at a time.
    func refillSmartShuffle() {
        guard smartShuffleTask == nil, player.shuffleMode == .smart, !isOffline,
              let session, let database, let seed = player.current else { return }
        let client = JellyfinClient(session: session, identity: identity, transport: transport)
        smartShuffleTask = Task {
            defer { smartShuffleTask = nil }
            var ids: [String] = []
            if jadeServer.isConnected, let list = try? await jadeServer.radio(trackId: seed.id) {
                ids = list.tracks.map(\.trackId)
            }
            if ids.count < 5, let page = try? await client.instantMix(userId: session.userId, itemId: seed.id) {
                ids += page.items.map(\.id)
            }
            let tracks = ((try? database.tracks(ids: ids)) ?? []).filter(isPlayable)
            player.insertSuggestions(tracks)
        }
    }

    @ObservationIgnored private var reportTask: Task<Void, Never>?
    @ObservationIgnored private var reportAgain = false

    /// Sends finished plays: to Jellyfin the ones that count (its play counts, seen by every app),
    /// to Jade-Server all of them when it is connected (for suggestions). Offline they wait on the device.
    func reportPlays() {
        guard !Self.isDemo, !isOffline, let session, let database else { return }
        guard reportTask == nil else { reportAgain = true; return }
        let counts = JellyfinPlayCounts(client: JellyfinClient(session: session, identity: identity, transport: transport), userId: session.userId)
        let history: PlayHistoryDestination? = jadeServer.isConnected ? JadeServerPlays(server: jadeServer) : nil
        reportTask = Task {
            await PlayReporter(db: database).flush(jellyfin: counts, server: history)
            reportTask = nil
            if reportAgain {
                reportAgain = false
                reportPlays()
            }
        }
    }

    /// Songs with lyrics on the device (shown in Account).
    private(set) var lyricsCount = 0
    private var lyricsTask: Task<Void, Never>?

    /// Copies the lyrics of the library onto the device, so the search looks inside them. Runs after the sync,
    /// apart from it (it can take a while the first time); stops offline and resumes at the next sync.
    private func indexLyricsInBackground(database: AppDatabase, client: JellyfinClient) {
        guard lyricsTask == nil else { return }
        lyricsCount = (try? database.lyricsCount()) ?? 0
        let indexer = LyricsIndexer(db: database, source: JellyfinLyricsSource(client: client))
        lyricsTask = Task {
            defer { lyricsTask = nil }
            await forgetLyricsChangedByServer(database: database)
            try? await indexer.run()
            if self.database === database { lyricsCount = (try? database.lyricsCount()) ?? 0 }
        }
    }

    /// Jade-Server adds missing lyrics and replaces wrong ones in Jellyfin: the copies kept on the phone for
    /// those songs are forgotten, so the indexer fetches the new ones.
    private func forgetLyricsChangedByServer(database: AppDatabase) async {
        guard jadeServer.isConnected, !Self.isDemo else { return }
        let key = "jadeserver.lyricsChangesUntil"
        guard let changes = try? await jadeServer.lyricsChanges(since: UserDefaults.standard.string(forKey: key)) else { return }
        do {
            try await database.forgetLyrics(trackIds: changes.trackIds)
            for id in changes.trackIds { lyricsCache[id] = nil }
            UserDefaults.standard.set(changes.until, forKey: key)
        } catch {
            // Asked again at the next sync.
        }
    }

    private static func openDatabase(for session: JellyfinSession) async throws -> AppDatabase {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = support.appendingPathComponent("Jade", isDirectory: true)
        let database = try AppDatabase.onDisk(at: folder.appendingPathComponent("library.sqlite"))
        // The library can always be rebuilt from Jellyfin: keep it out of iCloud backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try await database.claim(owner: "\(session.serverId)/\(session.userId)")
        return database
    }
}

/// Plays that count go to Jellyfin one by one, with the time they happened.
struct JellyfinPlayCounts: PlayCountDestination {
    let client: JellyfinClient
    let userId: String

    func markPlayed(trackId: String, at date: Date) async throws {
        try await client.markPlayed(userId: userId, itemId: trackId, at: date)
    }
}

/// Every play goes to Jade-Server in batches.
struct JadeServerPlays: PlayHistoryDestination {
    let server: JadeServerModel

    func send(_ plays: [PendingPlay]) async throws {
        let uploads = plays.map {
            PlayUpload(trackId: $0.trackId, startedAt: $0.playedAt, secondsPlayed: $0.secondsPlayed,
                       durationSeconds: $0.durationSeconds, skipped: $0.skipped, context: $0.context)
        }
        try await server.sendPlays(uploads)
    }
}

enum AppRoute: Hashable {
    case album(AlbumRecord)
    case artist(ArtistRecord)
}

extension JellyfinError {
    /// Message shown to the person, in the app language.
    var message: String {
        switch self {
        case .invalidAddress: String(localized: "L'indirizzo del server non è valido.")
        case .serverUnreachable: String(localized: "Non riesco a raggiungere il server. Controlla l'indirizzo e la connessione.")
        case .timedOut: String(localized: "Il server ci sta mettendo troppo a rispondere. Riprova tra poco.")
        case .unsupportedVersion(let version): String(localized: "Il server usa Jellyfin \(version). Jade richiede Jellyfin 10.10 o successivo.")
        case .invalidCredentials: String(localized: "Nome utente o password non corretti.")
        case .http(let code): String(localized: "Il server ha risposto con un errore (\(code)).")
        case .decoding: String(localized: "Il server ha risposto in un formato inatteso.")
        case .otherServer: String(localized: "A quell'indirizzo c'è un altro server Jellyfin, non il tuo.")
        }
    }
}

/// Opens the sheet to join a room, with the invite when it came from a link.
struct JamJoinRequest: Identifiable {
    let id = UUID()
    var invite: JamInvite.Parsed?
}
