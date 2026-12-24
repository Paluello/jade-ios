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
    /// The opening in progress: whoever asks meanwhile waits for the same one.
    @ObservationIgnored private var opening: (info: BridgeInfo, task: Task<Bool, Never>)?

    var isOpen: Bool { if case .open = state { true } else { false } }
    var jellyfinURL: URL? { if case .open(let url, _) = state { url } else { nil } }
    var serverURL: URL? { if case .open(_, let url) = state { url } else { nil } }

    /// Opens the tunnel, or checks that the open one still works and opens it again if it does not.
    /// `jellyfin` and `server` are the home addresses whose paths the local ones keep.
    @discardableResult
    func open(_ info: BridgeInfo, jellyfin: URL, server: URL) async -> Bool {
        if let opening {
            let done = await opening.task.value
            if opening.info == info { return done }
        }
        let task = Task { await reallyOpen(info, jellyfin: jellyfin, server: server) }
        opening = (info, task)
        let done = await task.value
        if opening?.task == task { opening = nil }
        return done
    }

    /// Waits for the opening in progress, if there is one.
    func settled() async {
        _ = await opening?.task.value
    }

    private func reallyOpen(_ info: BridgeInfo, jellyfin: URL, server: URL) async -> Bool {
        if let tunnel, let serverURL, openedWith == info, await tunnel.answers(at: serverURL) { return true }
        // Closed (unpaired, signed out) while it was being checked: it stays closed.
        if Task.isCancelled { return false }
        drop()
        state = .connecting
        problem = nil
        let tunnel = BridgeTunnel(info: info)
        tunnel.onProblem = { [weak self] message in Task { @MainActor in self?.problem = message } }
        do {
            let ports = try await tunnel.start()
            try Task.checkCancellation()
            guard let jellyfinPort = ports[.jellyfin], let serverPort = ports[.server] else { throw JadeServerError.unreachable }
            self.tunnel = tunnel
            openedWith = info
            state = .open(jellyfin: JadeBridge.local(jellyfin, port: jellyfinPort), server: JadeBridge.local(server, port: serverPort))
            watchPath()
            return true
        } catch {
            Task { await tunnel.stop() }
            if Task.isCancelled { return false }
            state = .failed(String(localized: "Non raggiungo Jade-Server: \(error.localizedDescription)"))
            return false
        }
    }

    func close() async {
        opening?.task.cancel()
        opening = nil
        drop()
    }

    /// Forgets the tunnel at once; a dead one can take a while to stop, and nobody waits for it.
    private func drop() {
        infoTask?.cancel()
        infoTask = nil
        if let tunnel { Task { await tunnel.stop() } }
        tunnel = nil
        openedWith = nil
        state = .closed
        path = nil
        problem = nil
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
