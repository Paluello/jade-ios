import Foundation
import Observation
import JadeCore
import JadeServerKit
import JellyfinKit

/// The optional link to Jade-Server: finding it, connecting with the Jellyfin session the app already has,
/// and the count of requests waiting for the person. Without a link, nothing in the app depends on it.
@Observable @MainActor
final class JadeServerModel {
    enum Discovery: Equatable {
        case idle
        case searching
        case found(URL)
        case notFound
    }

    private(set) var link: JadeServerLink?
    private(set) var health: ServerHealth?
    private(set) var discovery: Discovery = .idle
    private(set) var summary = RequestSummary()
    /// How to reach the server from outside home (server 1.5+), saved while at home.
    private(set) var bridgeInfo: BridgeInfo?
    /// Where a paired Jade-Server is called now: directly, or at the bridge's local address (see BridgeModel).
    /// Nil: the saved address.
    private(set) var bridgeURL: URL?
    /// Paired and reached without iroh: on the home network or through a VPN.
    private(set) var isDirect = false

    var isConnected: Bool { link != nil }

    @ObservationIgnored private let secrets = KeychainSecretStore()
    /// In the demo mode (screenshots) a pretend server answers, already connected.
    @ObservationIgnored private let transport: any HTTPTransport = AppModel.isDemo ? DemoServerTransport() : URLSessionTransport()
    @ObservationIgnored private var jellyfinSession: @MainActor () -> JellyfinSession? = { nil }
    /// Puts the bridge back in order when a call finds nobody (see `AppModel.reopenBridge`).
    @ObservationIgnored var reopenBridge: (@Sendable () async -> URL?)?
    private static let key = "jadeserver.link"
    private static let bridgeKey = "jadeserver.bridge"

    /// Reads the saved link. `session` gives the current Jellyfin session, used to connect and reconnect.
    func start(session: @escaping @MainActor () -> JellyfinSession?) {
        jellyfinSession = session
        if AppModel.isDemo {
            link = DemoServerTransport.link
            Task { await refreshHealth(); await refreshSummary() }
            return
        }
        if let data = try? secrets.read(Self.key), let saved = try? JSONDecoder().decode(JadeServerLink.self, from: data) {
            link = saved
        }
        if let data = try? secrets.read(Self.bridgeKey), let saved = try? JSONDecoder().decode(BridgeInfo.self, from: data) {
            bridgeInfo = saved
        }
    }

    /// Keeps how to reach the server through iroh (from GET /bridge, or from pairing with a code).
    func saveBridge(_ info: BridgeInfo) {
        guard info != bridgeInfo, let data = try? JSONEncoder().encode(info) else { return }
        try? secrets.write(data, for: Self.bridgeKey)
        bridgeInfo = info
    }

    /// The way for every call from now on; nil goes back to the saved address.
    func useBridge(_ url: URL?, direct: Bool = false) {
        bridgeURL = url
        isDirect = direct && url != nil
    }

    /// At home: asks the server how to reach it from outside and keeps the answer for later.
    /// Older servers (before 1.5) answer 404 and nothing changes.
    func refreshBridge() async {
        guard !AppModel.isDemo, isConnected, bridgeURL == nil else { return }
        guard let info = try? await perform({ try await $0.bridge() }), info.isUsable else { return }
        saveBridge(info)
    }

    var client: JadeServerClient? {
        link.map {
            JadeServerClient(baseURL: bridgeURL ?? $0.baseURL, token: $0.token, transport: transport,
                             recover: bridgeInfo == nil ? nil : reopenBridge)
        }
    }

    /// The paired Jade-Server at an address of its own, without iroh. `proven` is false for servers before 1.8.4.
    func findDirect(_ info: BridgeInfo, saved: URL, jellyfin: URL?) async -> (url: URL, proven: Bool)? {
        await JadeServerClient.findDirect(among: JadeServerClient.directCandidates(saved: saved, jellyfin: jellyfin),
                                          key: info.token, transport: transport)
    }

    /// Looks for Jade-Server on the same machine as Jellyfin (port 8484).
    func discover() async {
        guard !isConnected, let jellyfin = jellyfinSession()?.baseURL else { return }
        discovery = .searching
        let found = await JadeServerClient.find(among: JadeServerClient.guesses(nearJellyfin: jellyfin), transport: transport)
        if let (url, health) = found {
            self.health = health
            discovery = .found(url)
        } else {
            discovery = .notFound
        }
    }

    /// At launch and after signing in: if no link is saved (a new install, an app installed again from AltStore,
    /// or a link lost earlier), looks for Jade-Server next to Jellyfin and connects by itself. It uses the same
    /// Jellyfin access, so there is nothing to ask. Errors are left for Account › Jade-Server to show.
    func connectIfFound() async {
        guard !AppModel.isDemo, !isConnected else { return }
        await discover()
        guard case .found(let url) = discovery else { return }
        try? await connect(to: url)
    }

    /// Connects to an address the person typed (or the one found automatically).
    func connect(address: String) async throws {
        let urls = try JadeServerClient.candidates(from: address)
        guard let (url, _) = await JadeServerClient.find(among: urls, transport: transport) else {
            throw JadeServerError.unreachable
        }
        try await connect(to: url)
    }

    /// `url` is where to call now; `home` is the address to save (they differ only through the bridge).
    func connect(to url: URL, home: URL? = nil) async throws {
        guard let session = jellyfinSession() else { throw JadeServerError.unauthorized }
        let client = JadeServerClient(baseURL: url, transport: transport)
        health = try await client.health()
        let signedIn = try await client.signIn(jellyfinToken: session.accessToken)
        let newLink = JadeServerLink(baseURL: home ?? signedIn.baseURL, token: signedIn.token, user: signedIn.user)
        try secrets.write(try JSONEncoder().encode(newLink), for: Self.key)
        link = newLink
        discovery = .idle
        await refreshSummary()
        await refreshBridge()
    }

    func disconnect() {
        guard !AppModel.isDemo else { return }
        try? secrets.delete(Self.key)
        try? secrets.delete(Self.bridgeKey)
        bridgeInfo = nil
        link = nil
        health = nil
        summary = RequestSummary()
        discovery = .idle
    }

    func refreshHealth() async {
        guard let client else { return }
        health = try? await client.health()
    }

    func refreshSummary() async {
        guard isConnected, let value = try? await perform({ try await $0.summary() }) else { return }
        summary = value
    }

    // MARK: - Suggestions

    func forYou(limit: Int = 40) async throws -> SuggestionList { try await perform { try await $0.forYou(limit: limit) } }
    func rediscover(limit: Int = 20) async throws -> SuggestionList { try await perform { try await $0.rediscover(limit: limit) } }
    func radio(trackId: String? = nil, albumId: String? = nil, artist: String? = nil) async throws -> SuggestionList {
        try await perform { try await $0.radio(trackId: trackId, albumId: albumId, artist: artist) }
    }
    func mixes() async throws -> [MixSummary] { try await perform { try await $0.mixes(language: AppLanguage.code) } }
    func mix(id: String) async throws -> MixDetail { try await perform { try await $0.mix(id: id, language: AppLanguage.code) } }
    func refreshMix(id: String) async throws -> MixDetail { try await perform { try await $0.refreshMix(id: id, language: AppLanguage.code) } }
    func mixOptions() async throws -> MixOptions { try await perform { try await $0.mixOptions(language: AppLanguage.code) } }
    func createMix(mood: String?, seed: MixSeed?, minutes: Int) async throws -> MixDetail {
        try await perform { try await $0.createMix(mood: mood, seed: seed, minutes: minutes, language: AppLanguage.code) }
    }
    func deleteMix(id: String) async throws { _ = try await perform { try await $0.deleteMix(id: id); return true } }
    func hide(kind: String, key: String, label: String) async throws {
        _ = try await perform { try await $0.hide(kind: kind, key: key, label: label); return true }
    }
    func unhide(_ item: HiddenSuggestion) async throws {
        _ = try await perform { try await $0.unhide(kind: item.kind, key: item.key); return true }
    }
    func hidden() async throws -> [HiddenSuggestion] { try await perform { try await $0.hidden() } }
    func libraryHealth() async throws -> LibraryHealth { try await perform { try await $0.libraryHealth() } }
    func playsSummary() async throws -> PlaysSummary { try await perform { try await $0.playsSummary() } }
    func indexLibrary() async throws { _ = try await perform { try await $0.indexLibrary(); return true } }
    func libraryCheckup() async throws -> LibraryCheckup { try await perform { try await $0.libraryCheckup() } }
    func moveToTrash(folders: [String]) async throws -> [MovedCopy] { try await perform { try await $0.moveToTrash(folders: folders) } }
    func trash() async throws -> [TrashItem] { try await perform { try await $0.trash() } }
    func restore(_ item: TrashItem) async throws { _ = try await perform { try await $0.restore(item); return true } }

    // MARK: - Lyrics (server 1.4 and later; older servers answer 404 and the app goes on as before)

    func lyricsReport(trackId: String) async throws -> LyricsReport { try await perform { try await $0.lyricsReport(trackId: trackId) } }
    func lyricsChanges(since: String?) async throws -> LyricsChanges { try await perform { try await $0.lyricsChanges(since: since) } }
    func sendLyricsSignal(trackId: String) async throws { _ = try await perform { try await $0.sendLyricsSignal(trackId: trackId) } }

    /// Sends finished plays to the server, signing in again if needed.
    func sendPlays(_ plays: [PlayUpload]) async throws {
        _ = try await perform { try await $0.sendPlays(plays) }
    }

    /// Runs a call for the screens, with errors that suit how the server is reached.
    func perform<T: Sendable>(_ call: (JadeServerClient) async throws -> T) async throws -> T {
        do {
            return try await signedIn(call)
        } catch JadeServerError.unreachable where bridgeInfo != nil {
            // Paired: it is reached from any network, so "the same network" would be wrong advice.
            throw JadeServerError.pairedUnreachable
        }
    }

    /// Runs a call; if the server's access expired, signs in again with the Jellyfin session and retries once.
    private func signedIn<T: Sendable>(_ call: (JadeServerClient) async throws -> T) async throws -> T {
        guard let client else { throw JadeServerError.unauthorized }
        do {
            return try await call(client)
        } catch JadeServerError.unauthorized {
            guard let link else { throw JadeServerError.unauthorized }
            // Only a real refusal forgets the link. Any other error (away from home, server restarting)
            // is thrown as it is and the link stays: it was forgotten before, and the app then looked
            // as if Jade-Server had never been connected.
            do {
                try await connect(to: bridgeURL ?? link.baseURL, home: link.baseURL)
            } catch JadeServerError.unauthorized {
                // Jade-Server really refuses this Jellyfin access: forget the link.
                disconnect()
                throw JadeServerError.unauthorized
            }
            guard let fresh = self.client else { throw JadeServerError.unauthorized }
            return try await call(fresh)
        }
    }
}

extension JadeServerError {
    /// Message shown to the person, in the app language.
    var message: String {
        switch self {
        case .invalidAddress: String(localized: "L'indirizzo non è valido.")
        case .unreachable: String(localized: "Non trovo Jade-Server a quell'indirizzo. Controlla che sia acceso e che il telefono sia nella stessa rete.")
        case .pairedUnreachable: String(localized: "Non riesco a collegarmi a Jade-Server. Controlla che sia acceso e che il telefono abbia internet, poi riprova.")
        case .notJadeServer: String(localized: "A quell'indirizzo risponde qualcosa, ma non è Jade-Server.")
        case .unauthorized: String(localized: "Jade-Server non riconosce il tuo accesso a Jellyfin. Esci e rientra in Jade, poi riprova.")
        case .api(let code, let message): Self.apiMessages[code] ?? message
        case .alreadyInLibrary(let album): String(localized: "Ce l'hai già in libreria: \(album.artist) – \(album.name).")
        case .decoding: String(localized: "Jade-Server ha risposto in un formato inatteso. Forse va aggiornato.")
        }
    }

    private static let apiMessages: [String: String] = [
        "jellyfin_unreachable": String(localized: "Jade-Server non riesce a raggiungere Jellyfin."),
        "catalog_unavailable": String(localized: "MusicBrainz non risponde in questo momento. Riprova tra poco."),
        "not_found": String(localized: "Non trovato."),
        "no_edition": String(localized: "Questo album non ha edizioni da scaricare."),
        "no_tracks": String(localized: "Questa edizione non ha l'elenco dei brani su MusicBrainz."),
        "invalid_state": String(localized: "Questa azione non è più possibile: la richiesta è cambiata nel frattempo."),
        "unknown_candidate": String(localized: "Questa copia non è più disponibile."),
        "busy": String(localized: "L'album si sta spostando nella libreria, riprova tra un momento."),
        "admin_only": String(localized: "Solo un amministratore di Jellyfin può farlo."),
        "no_seed": String(localized: "Scegli un brano, un album o un artista."),
        "would_remove_all": String(localized: "Di ogni album deve restare almeno una copia."),
        "not_a_duplicate": String(localized: "La libreria è cambiata: ricarica il controllo e riprova."),
        "confirm_required": String(localized: "Serve la conferma prima di spostare file."),
        "already_exists": String(localized: "Nella libreria c'è già una cartella con quel nome."),
    ]
}

extension Error {
    /// Message for any error from Jade-Server calls.
    var jadeServerMessage: String {
        (self as? JadeServerError)?.message ?? localizedDescription
    }
}
