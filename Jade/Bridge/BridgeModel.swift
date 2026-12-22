import Foundation
import Observation
import JadeServerKit
import JellyfinKit

/// The iroh link to Jade-Server: open whenever Jade-Server is paired, at home and away. Jade-Server's own
/// calls always go through it; Jellyfin goes through it when home does not answer (or always, if chosen).
@Observable @MainActor
final class BridgeModel {
    enum State: Equatable {
        case closed
        case connecting
        /// The local addresses that stand for Jellyfin and Jade-Server.
        case open(jellyfin: URL, server: URL)
        case failed(String)
    }

    private(set) var state: State = .closed
    /// Direct or through a relay, with the round trip.
    private(set) var path: BridgePath?
    private(set) var problem: String?
    @ObservationIgnored private var tunnel: BridgeTunnel?
    @ObservationIgnored private var infoTask: Task<Void, Never>?
    @ObservationIgnored private var openedWith: BridgeInfo?

    var isOpen: Bool { if case .open = state { true } else { false } }
    var jellyfinURL: URL? { if case .open(let url, _) = state { url } else { nil } }
    var serverURL: URL? { if case .open(_, let url) = state { url } else { nil } }

    /// Opens the tunnel (once). `jellyfin` and `server` are the home addresses whose paths the local ones keep.
    @discardableResult
    func open(_ info: BridgeInfo, jellyfin: URL, server: URL) async -> Bool {
        if isOpen, openedWith == info { return true }
        if isOpen { await close() }
        state = .connecting
        problem = nil
        let tunnel = BridgeTunnel(info: info)
        tunnel.onProblem = { [weak self] message in Task { @MainActor in self?.problem = message } }
        do {
            let ports = try await tunnel.start()
            guard let jellyfinPort = ports[.jellyfin], let serverPort = ports[.server] else { throw JadeServerError.unreachable }
            self.tunnel = tunnel
            openedWith = info
            state = .open(jellyfin: JadeBridge.local(jellyfin, port: jellyfinPort), server: JadeBridge.local(server, port: serverPort))
            watchPath()
            return true
        } catch {
            await tunnel.stop()
            state = .failed(String(localized: "Non raggiungo Jade-Server: \(error.localizedDescription)"))
            return false
        }
    }

    func close() async {
        infoTask?.cancel()
        infoTask = nil
        let tunnel = self.tunnel
        self.tunnel = nil
        openedWith = nil
        state = .closed
        path = nil
        problem = nil
        await tunnel?.stop()
    }

    private func watchPath() {
        infoTask?.cancel()
        infoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let tunnel = self?.tunnel else { return }
                let path = await tunnel.path()
                self?.path = path
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
