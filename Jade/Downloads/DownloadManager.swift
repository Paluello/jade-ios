import BackgroundTasks
import Foundation
import Observation
import UIKit
import JadeCore
import JellyfinKit

/// Keeps songs on the device for offline listening.
///
/// Files come down through a background `URLSession`, so downloads go on with the app closed or the phone locked,
/// and iOS retries them when the network comes back. The database is the queue: what is asked for survives a
/// relaunch, and anything queued without a running task is started again at launch.
///
/// Away from home they come through Jade-Server's bridge instead (`route(through:)`). The bridge lives inside the
/// app, so those transfers run in the app too: iOS keeps them going behind its progress card, and whatever is
/// interrupted goes back in the queue.
@Observable @MainActor
final class DownloadManager {
    static let sessionIdentifier = "me.paluello.jade.downloads"
    /// Impostazioni › Download › "Scarica solo con Wi-Fi".
    static let wifiOnlyKey = "jade.downloads.wifiOnly"

    /// Download state per song, for badges and buttons.
    private(set) var states: [String: DownloadRecord.State] = [:]
    /// Songs currently transferring, with their progress (0...1).
    private(set) var progress: [String: Double] = [:]
    private(set) var downloadedBytes: Int64 = 0

    var activeCount: Int { states.values.filter { $0 == .queued }.count }
    var doneCount: Int { states.values.filter { $0 == .done }.count }
    /// Songs finished in the current batch (since the queue was last empty).
    @ObservationIgnored private var batchDone = 0
    /// Share of the current batch that is done, counting partial songs.
    var overallProgress: Double {
        let active = activeCount
        guard active > 0 else { return 1 }
        let partial = progress.values.reduce(0, +)
        return min((Double(batchDone) + partial) / Double(batchDone + active), 1)
    }
    var failedCount: Int { states.values.filter { $0 == .failed }.count }

    /// Songs were asked for: their covers must be on the device too.
    @ObservationIgnored var onDownload: @MainActor () -> Void = {}

    @ObservationIgnored private var database: AppDatabase?
    @ObservationIgnored private var session: JellyfinSession?
    @ObservationIgnored private var urlSession: URLSession?
    @ObservationIgnored private var delegate: DownloadDelegate?
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var observeTask: Task<Void, Never>?
    /// False until the transfers of a previous run are known.
    @ObservationIgnored private var attached = false

    // Through Jade-Server.
    @ObservationIgnored private var bridgeSession: JellyfinSession?
    @ObservationIgnored private var bridgeURLSession: URLSession?
    @ObservationIgnored private var bridgeInFlight: Set<String> = []
    /// Cancelled only to take another way: they start again as soon as the cancellation is through.
    @ObservationIgnored private var rerouting: Set<String> = []
    @ObservationIgnored private var interruptions: [String: Int] = [:]
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTime: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var continuedTask: BGContinuedProcessingTask?
    private static let bridgeTransfers = 3
    private static let taskPrefix = "me.paluello.jade.downloads."

    nonisolated static var folder: URL { folderNonisolated }

    /// Demo mode (screenshots): states come from the sample database, nothing is downloaded.
    func startDemo(database: AppDatabase, progress: [String: Double]) {
        self.database = database
        self.progress = progress
        observeTask?.cancel()
        observeTask = Task { [weak self] in
            do {
                for try await value in database.observeDownloadStates() {
                    self?.states = value
                    self?.downloadedBytes = (try? database.downloadedBytes()) ?? 0
                }
            } catch {}
        }
    }

    /// Called once signed in. Reattaches to transfers started in a previous run.
    func start(database: AppDatabase, session: JellyfinSession) {
        self.database = database
        self.session = session
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var folder = Self.folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        if urlSession == nil {
            let delegate = DownloadDelegate(manager: self)
            let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
            config.isDiscretionary = false
            config.sessionSendsLaunchEvents = true
            config.httpMaximumConnectionsPerHost = 4
            config.timeoutIntervalForResource = 24 * 3600
            self.delegate = delegate
            urlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        }

        observeTask?.cancel()
        observeTask = Task { [weak self] in
            do {
                for try await value in database.observeDownloadStates() {
                    self?.states = value
                    if !value.values.contains(.queued) { self?.batchDone = 0 }
                    self?.downloadedBytes = (try? database.downloadedBytes()) ?? 0
                }
            } catch {}
        }

        urlSession?.getAllTasks { tasks in
            let ids = Set(tasks.compactMap { DownloadTaskInfo(description: $0.taskDescription)?.trackId })
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inFlight.formUnion(ids)
                self.attached = true
                if self.bridgeSession != nil { self.leaveBackgroundSession() }
                self.pump()
            }
        }
    }

    /// The way to Jellyfin: `session` is the one through Jade-Server's bridge, nil when home answers directly.
    /// Called every time the way is checked, so it also picks up what was interrupted.
    func route(through session: JellyfinSession?) {
        let changed = bridgeSession != session
        bridgeSession = session
        if session != nil {
            if changed { leaveBackgroundSession() }
            // The request goes to this phone, so iOS can't apply "Solo con Wi-Fi" to it: Jade does.
            if waitsForWiFi { cancelBridgeTransfers() }
        }
        pump()
    }

    /// "Solo con Wi-Fi" was switched.
    func wifiOnlyChanged() {
        if bridgeSession != nil, waitsForWiFi { cancelBridgeTransfers() }
        pump()
    }

    var waitsForWiFi: Bool {
        UserDefaults.standard.bool(forKey: Self.wifiOnlyKey) && LocalNetwork.wifiAddress() == nil
    }

    /// Home does not answer: what waits for it in iOS's queue goes through the bridge.
    private func leaveBackgroundSession() {
        urlSession?.getAllTasks { tasks in
            Task { @MainActor [weak self] in
                guard let self, self.bridgeSession != nil else { return }
                for task in tasks {
                    if let id = DownloadTaskInfo(description: task.taskDescription)?.trackId { self.rerouting.insert(id) }
                    task.cancel()
                }
            }
        }
    }

    private func cancelBridgeTransfers() {
        rerouting.formUnion(bridgeInFlight)
        bridgeURLSession?.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
    }

    func localURL(for trackId: String) -> URL? {
        guard let name = try? database?.downloadedFileName(trackId: trackId) else { return nil }
        let url = Self.folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func state(of tracks: [TrackRecord]) -> CollectionState {
        guard !tracks.isEmpty else { return .none }
        let values = tracks.map { states[$0.id] }
        if values.allSatisfy({ $0 == .done }) { return .done }
        if values.contains(where: { $0 == .queued }) { return .downloading }
        return .none
    }

    enum CollectionState { case none, downloading, done }

    func download(_ tracks: [TrackRecord]) {
        guard let database else { return }
        let ids = tracks.map(\.id)
        Task {
            try? await database.enqueueDownloads(trackIds: ids)
            onDownload()
            pump()
            startContinuedTask()
        }
    }

    func remove(_ tracks: [TrackRecord]) {
        guard let database else { return }
        let ids = Set(tracks.map(\.id))
        cancelTasks(for: ids)
        Task {
            let files = (try? await database.removeDownloads(trackIds: Array(ids))) ?? []
            deleteFiles(files)
            if bridgeSession != nil { pump() }
        }
    }

    func removeAll() async {
        guard let database else { return }
        urlSession?.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        bridgeURLSession?.getAllTasks { tasks in tasks.forEach { $0.cancel() } }
        inFlight = []
        bridgeInFlight = []
        rerouting = []
        interruptions = [:]
        settleBackground()
        _ = try? await database.removeAllDownloads()
        // Gigabytes of files: delete them off the main thread so the app never freezes.
        let folder = Self.folder
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }.value
    }

    func retryFailed() {
        guard let database else { return }
        Task {
            interruptions = [:]
            try? await database.retryFailedDownloads()
            pump()
            startContinuedTask()
        }
    }

    /// Signing out: stop everything and delete the files (they belong to that account).
    func reset() async {
        observeTask?.cancel()
        resumeTask?.cancel()
        bridgeSession = nil
        await removeAll()
        states = [:]
        progress = [:]
        downloadedBytes = 0
        database = nil
        session = nil
    }

    /// Starts a transfer for every queued song that has none. iOS schedules them; at most 4 run at once.
    private func pump() {
        guard attached, let database, let session, let urlSession else { return }
        if let bridgeSession {
            pumpBridge(bridgeSession, database: database)
            return
        }
        // Signed in from away and the bridge is not open: wait in the queue.
        guard !session.homeIsUnknown else { return }
        let pending = (try? database.pendingDownloads()) ?? []
        for row in pending where !inFlight.contains(row.trackId) {
            let container = (try? database.track(id: row.trackId))?.container
            var request = URLRequest(url: JellyfinURLs.download(session: session, itemId: row.trackId))
            request.allowsCellularAccess = !UserDefaults.standard.bool(forKey: Self.wifiOnlyKey)
            request.timeoutInterval = 120
            let task = urlSession.downloadTask(with: request)
            task.taskDescription = DownloadTaskInfo(trackId: row.trackId, container: container).description
            inFlight.insert(row.trackId)
            task.resume()
        }
    }

    /// A few at a time: the rest stays in the queue, ready to go straight home if home answers again.
    private func pumpBridge(_ session: JellyfinSession, database: AppDatabase) {
        guard !waitsForWiFi else { settleBackground(); return }
        if bridgeURLSession == nil {
            let config = URLSessionConfiguration.default
            config.httpMaximumConnectionsPerHost = Self.bridgeTransfers
            config.timeoutIntervalForResource = 24 * 3600
            config.urlCache = nil
            bridgeURLSession = URLSession(configuration: config, delegate: DownloadDelegate(manager: self, viaBridge: true), delegateQueue: nil)
        }
        let pending = (try? database.pendingDownloads()) ?? []
        for row in pending where !inFlight.contains(row.trackId) {
            guard bridgeInFlight.count < Self.bridgeTransfers else { break }
            let container = (try? database.track(id: row.trackId))?.container
            var request = URLRequest(url: JellyfinURLs.download(session: session, itemId: row.trackId))
            request.timeoutInterval = 120
            guard let task = bridgeURLSession?.downloadTask(with: request) else { return }
            task.taskDescription = DownloadTaskInfo(trackId: row.trackId, container: container).description
            inFlight.insert(row.trackId)
            bridgeInFlight.insert(row.trackId)
            task.resume()
        }
        if bridgeInFlight.isEmpty { settleBackground() } else { beginBackgroundTime() }
    }

    /// Interrupted through the bridge: back in the queue, and another try in a while.
    private func resumeLater() {
        guard resumeTask == nil else { return }
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self else { return }
            self.resumeTask = nil
            self.pump()
        }
    }

    // MARK: - Going on with Jade in the background (bridge only)

    /// iOS's progress card, as for "Aggiorna libreria": only right after the person asked for a download.
    private func startContinuedTask() {
        guard bridgeSession != nil, !bridgeInFlight.isEmpty, continuedTask == nil else { return }
        let identifier = Self.taskPrefix + UUID().uuidString
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask, let self, !self.bridgeInFlight.isEmpty, self.continuedTask == nil else {
                    task.setTaskCompleted(success: true)
                    return
                }
                self.continuedTask = task
                task.progress.totalUnitCount = 1000
                // Stopped by iOS or from the card: what is left waits in the queue for Jade to open again.
                task.expirationHandler = { [weak self] in
                    Task { @MainActor in self?.endContinuedTask(success: false) }
                }
                self.updateContinuedTask()
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: String(localized: "Scarico la musica"), subtitle: String(localized: "Tramite Jade-Server"))
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    private func updateContinuedTask() {
        guard let task = continuedTask else { return }
        let left = activeCount
        task.updateTitle(String(localized: "Scarico la musica"), subtitle: left == 1 ? String(localized: "Manca 1 brano") : String(localized: "Mancano \(left) brani"))
        task.progress.completedUnitCount = Int64(overallProgress * 1000)
    }

    private func endContinuedTask(success: Bool) {
        continuedTask?.setTaskCompleted(success: success)
        continuedTask = nil
    }

    private func settleBackground() {
        endContinuedTask(success: true)
        endBackgroundTime()
    }

    private func beginBackgroundTime() {
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Download") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    private func cancelTasks(for ids: Set<String>) {
        for urlSession in [urlSession, bridgeURLSession] {
            urlSession?.getAllTasks { tasks in
                for task in tasks where ids.contains(DownloadTaskInfo(description: task.taskDescription)?.trackId ?? "") { task.cancel() }
            }
        }
        inFlight.subtract(ids)
        bridgeInFlight.subtract(ids)
        rerouting.subtract(ids)
    }

    private func deleteFiles(_ names: [String]) {
        let urls = names.map { Self.folder.appendingPathComponent($0) }
        Task.detached(priority: .utility) {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: - Delegate callbacks (already on the main actor)

    fileprivate func didProgress(trackId: String, fraction: Double) {
        progress[trackId] = fraction
        updateContinuedTask()
    }

    fileprivate func didFinish(trackId: String, result: Result<(String, Int64), DownloadFailure>) {
        inFlight.remove(trackId)
        let wasThroughBridge = bridgeInFlight.remove(trackId) != nil
        progress[trackId] = nil
        guard let database else { return }
        Task {
            switch result {
            case .success(let (name, bytes)):
                // Removed while it was finishing: drop the file.
                if (try? database.download(trackId: trackId)) != nil {
                    try? await database.markDownloaded(trackId: trackId, fileName: name, bytes: bytes)
                    batchDone = activeCount == 0 ? 0 : batchDone + 1
                } else {
                    deleteFiles([name])
                }
                interruptions[trackId] = nil
            case .failure(.cancelled):
                if rerouting.remove(trackId) != nil { pump() }
            case .failure(.interrupted(let message)):
                let count = (interruptions[trackId] ?? 0) + 1
                interruptions[trackId] = count
                if count >= 8 { try? await database.markDownloadFailed(trackId: trackId, error: message) }
            case .failure(.failed(let message)):
                try? await database.markDownloadFailed(trackId: trackId, error: message)
            }
            guard wasThroughBridge else { return }
            // The next one; to home iOS already has them all. A cancelled one has been dealt with above.
            switch result {
            case .failure(.interrupted): resumeLater()
            case .failure(.cancelled): break
            default: pump()
            }
            if bridgeInFlight.isEmpty { settleBackground() }
        }
    }

    fileprivate func didFinishBackgroundEvents() {
        AppDelegate.backgroundCompletion?()
        AppDelegate.backgroundCompletion = nil
    }
}

enum DownloadFailure: Error {
    case cancelled
    case failed(String)
    /// The way through Jade-Server dropped: the song goes back in the queue.
    case interrupted(String)
}

/// What a transfer is for, carried in `URLSessionTask.taskDescription` so it survives relaunches.
struct DownloadTaskInfo {
    let trackId: String
    let container: String?

    init(trackId: String, container: String?) { self.trackId = trackId; self.container = container }

    init?(description: String?) {
        guard let description, !description.isEmpty else { return nil }
        let parts = description.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        trackId = parts[0]
        container = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    }

    var description: String { "\(trackId)|\(container ?? "")" }
}

/// URLSession calls this on its own queue. The finished file must be moved before the callback returns,
/// so that part happens here; everything else hops to the main actor.
final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var manager: DownloadManager?
    /// Results of moved files, read in `didCompleteWithError`, which always comes after.
    private let lock = NSLock()
    private var finished: [Int: Result<(String, Int64), DownloadFailure>] = [:]

    private let viaBridge: Bool

    init(manager: DownloadManager, viaBridge: Bool = false) {
        self.manager = manager
        self.viaBridge = viaBridge
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let info = DownloadTaskInfo(description: downloadTask.taskDescription) else { return }
        let result: Result<(String, Int64), DownloadFailure>
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) {
            result = .failure(.failed(String(localized: "Il server ha risposto \(status)")))
        } else {
            let name = DownloadNaming.fileName(trackId: info.trackId, suggested: downloadTask.response?.suggestedFilename, container: info.container)
            let destination = DownloadManager.folderNonisolated.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: DownloadManager.folderNonisolated, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                let bytes = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                result = .success((name, bytes))
            } catch {
                result = .failure(.failed(error.localizedDescription))
            }
        }
        lock.withLock { finished[downloadTask.taskIdentifier] = result }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0, let id = DownloadTaskInfo(description: downloadTask.taskDescription)?.trackId else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor [weak manager] in manager?.didProgress(trackId: id, fraction: fraction) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = DownloadTaskInfo(description: task.taskDescription)?.trackId else { return }
        let moved = lock.withLock { finished.removeValue(forKey: task.taskIdentifier) }
        let result: Result<(String, Int64), DownloadFailure>
        if let error {
            if (error as? URLError)?.code == .cancelled {
                result = .failure(.cancelled)
            } else {
                result = .failure(viaBridge ? .interrupted(error.localizedDescription) : .failed(error.localizedDescription))
            }
        } else {
            result = moved ?? .failure(.failed(String(localized: "Download incompleto")))
        }
        Task { @MainActor [weak manager] in manager?.didFinish(trackId: id, result: result) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak manager] in manager?.didFinishBackgroundEvents() }
    }
}

extension DownloadManager {
    /// Same as `folder`, usable from the delegate's queue.
    nonisolated static var folderNonisolated: URL {
        let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Jade/Downloads", isDirectory: true)
    }
}
