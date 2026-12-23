import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import JellyfinKit

/// Gets covers from Jellyfin into the `CoverStore`, asking once for each even when many views want it.
public actor CoverLoader {
    public nonisolated let store: CoverStore
    private let transport: any HTTPTransport
    /// The address counts too: asking again another way must not wait for one that doesn't answer.
    private struct Job: Hashable { let ref: CoverRef; let size: CoverSize; let server: URL }
    private var running: [Job: Task<URL, Error>] = [:]

    public init(store: CoverStore, transport: any HTTPTransport) {
        self.store = store
        self.transport = transport
    }

    /// The cover on the device, downloaded first if it is not there.
    public func file(for ref: CoverRef, size: CoverSize, session: JellyfinSession) async throws -> URL {
        if let file = store.file(for: ref, size: size) { return file }
        let job = Job(ref: ref, size: size, server: session.baseURL)
        if let task = running[job] { return try await task.value }
        let task = Task { [store, transport] in
            var request = URLRequest(url: JellyfinURLs.image(session: session, itemId: ref.itemId, tag: ref.tag, maxWidth: size.rawValue))
            request.timeoutInterval = 30
            let (data, response) = try await transport.send(request)
            guard response.statusCode == 200, !data.isEmpty else { throw CoverError.notAvailable }
            try Task.checkCancellation()
            return try store.save(data, for: ref, size: size)
        }
        running[job] = task
        defer { if running[job] == task { running[job] = nil } }
        return try await task.value
    }

    /// Brings down the covers that are missing, a few at a time. `session` is asked again before each one: nil stops
    /// (signed out, Wi-Fi left), and a new way to Jellyfin is followed. Gives up when Jellyfin stops answering.
    public func keep(_ refs: [CoverRef], size: CoverSize, session: @escaping @Sendable () async -> JellyfinSession?) async {
        let missing = refs.filter { store.file(for: $0, size: size) == nil }
        var next = missing.makeIterator()
        var failuresInARow = 0
        await withTaskGroup(of: Outcome.self) { group in
            func start() {
                guard let ref = next.next() else { return }
                group.addTask {
                    guard !Task.isCancelled, let session = await session() else { return .stop }
                    do {
                        _ = try await self.file(for: ref, size: size, session: session)
                        return .done
                    } catch CoverError.notAvailable {
                        // Jellyfin answered: only this image is missing.
                        return .done
                    } catch {
                        return .failed
                    }
                }
            }
            for _ in 0..<3 { start() }
            for await outcome in group {
                switch outcome {
                case .done: failuresInARow = 0
                case .failed: failuresInARow += 1
                case .stop: return
                }
                if failuresInARow >= 5 { return }
                start()
            }
        }
    }

    private enum Outcome: Sendable { case done, failed, stop }

    /// Signing out: nothing still on its way may land in the store.
    public func reset() {
        for task in running.values { task.cancel() }
        running = [:]
        store.removeAll()
    }
}

public enum CoverError: Error { case notAvailable }
