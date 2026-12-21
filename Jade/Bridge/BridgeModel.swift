import Foundation
import Observation
import JadeServerKit
import JellyfinKit

/// "Fuori casa": whether Jade talks to Jellyfin directly (at home) or through Jade-Server's iroh bridge.
/// The app decides by itself: it tries home first, and uses the bridge only when home does not answer.
@Observable @MainActor
final class BridgeModel {
    enum State: Equatable {
        /// Jellyfin answers directly (or there is no bridge to use).
        case home
        case connecting
        /// Through the bridge; the local addresses that stand for Jellyfin and Jade-Server.
        case away(jellyfin: URL, server: URL)
        case failed(String)
    }

    private(set) var state: State = .home
    /// "Diretto · 40 ms" or "Tramite relay · 120 ms" while away.
    private(set) var pathInfo: String?
    private(set) var problem: String?
    @ObservationIgnored private var tunnel: BridgeTunnel?
    @ObservationIgnored private var infoTask: Task<Void, Never>?

    var isAway: Bool { if case .away = state { true } else { false } }

    /// Opens the tunnel and returns the addresses to use in place of `jellyfin` and `server`.
    func open(_ info: BridgeInfo, jellyfin: URL, server: URL) async -> State {
        if case .away = state { return state }
        state = .connecting
        problem = nil
        let tunnel = BridgeTunnel(info: info)
        tunnel.onProblem = { [weak self] message in Task { @MainActor in self?.problem = message } }
        do {
            let ports = try await tunnel.start()
            guard let jellyfinPort = ports[.jellyfin], let serverPort = ports[.server] else { throw JadeServerError.unreachable }
            self.tunnel = tunnel
            state = .away(jellyfin: JadeBridge.local(jellyfin, port: jellyfinPort), server: JadeBridge.local(server, port: serverPort))
            watchPath()
        } catch {
            await tunnel.stop()
            state = .failed("Non raggiungo Jade-Server da qui: \(error.localizedDescription)")
        }
        return state
    }

    func close() async {
        infoTask?.cancel()
        infoTask = nil
        let tunnel = self.tunnel
        self.tunnel = nil
        state = .home
        pathInfo = nil
        problem = nil
        await tunnel?.stop()
    }

    private func watchPath() {
        infoTask?.cancel()
        infoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let tunnel = self?.tunnel else { return }
                let info = await tunnel.pathInfo()
                self?.pathInfo = info
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}
