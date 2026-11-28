import Foundation
import GRDB

/// Bookkeeping for songs kept on the device. The files themselves are handled by the app.
extension AppDatabase {
    /// Queues songs for download. Songs already on the device or queued stay as they are; failed ones are retried.
    public func enqueueDownloads(trackIds: [String], at date: Date = Date()) async throws {
        try await writer.write { db in
            for id in trackIds {
                if var existing = try DownloadRecord.fetchOne(db, key: id) {
                    guard existing.state == .failed else { continue }
                    existing.state = .queued
                    existing.error = nil
                    try existing.update(db)
                } else {
                    try DownloadRecord(trackId: id, addedAt: date).insert(db)
                }
            }
        }
    }

    public func pendingDownloads() throws -> [DownloadRecord] {
        try writer.read { try DownloadRecord.filter(Column("state") == DownloadRecord.State.queued.rawValue)
            .order(Column("addedAt"), Column("rowid")).fetchAll($0) }
    }

    public func download(trackId: String) throws -> DownloadRecord? {
        try writer.read { try DownloadRecord.fetchOne($0, key: trackId) }
    }

    public func markDownloaded(trackId: String, fileName: String, bytes: Int64) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE download SET state = 'done', fileName = ?, bytes = ?, error = NULL WHERE trackId = ?",
                           arguments: [fileName, bytes, trackId])
        }
    }

    public func markDownloadFailed(trackId: String, error: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE download SET state = 'failed', error = ? WHERE trackId = ?", arguments: [error, trackId])
        }
    }

    public func retryFailedDownloads() async throws {
        try await writer.write { try $0.execute(sql: "UPDATE download SET state = 'queued', error = NULL WHERE state = 'failed'") }
    }

    /// The local file name of a finished download, or nil.
    public func downloadedFileName(trackId: String) throws -> String? {
        try writer.read { try String.fetchOne($0, sql: "SELECT fileName FROM download WHERE trackId = ? AND state = 'done'", arguments: [trackId]) }
    }

    public func downloadedBytes() throws -> Int64 {
        try writer.read { try Int64.fetchOne($0, sql: "SELECT COALESCE(SUM(bytes), 0) FROM download WHERE state = 'done'") ?? 0 }
    }

    public func observeDownloadedTracks() -> AsyncThrowingStream<[TrackRecord], Error> {
        observe { try TrackRecord.fetchAll($0, sql: """
            SELECT track.* FROM track JOIN download ON download.trackId = track.id
            WHERE download.state = 'done' ORDER BY track.name
            """) }
    }

    /// Albums with at least one song on the device: what Home shows offline.
    public func observeDownloadedAlbums() -> AsyncThrowingStream<[AlbumRecord], Error> {
        observe { try AlbumRecord.fetchAll($0, sql: """
            SELECT * FROM album WHERE id IN (
                SELECT track.albumId FROM track JOIN download ON download.trackId = track.id WHERE download.state = 'done')
            ORDER BY sortName
            """) }
    }

    /// Download state of every song that has one: drives the little badges in lists.
    public func observeDownloadStates() -> AsyncThrowingStream<[String: DownloadRecord.State], Error> {
        observe { db in
            var states: [String: DownloadRecord.State] = [:]
            for row in try DownloadRecord.fetchAll(db) { states[row.trackId] = row.state }
            return states
        }
    }

    /// Forgets the downloads and returns the file names to delete.
    public func removeDownloads(trackIds: [String]) async throws -> [String] {
        try await writer.write { db in
            var files: [String] = []
            for id in trackIds {
                if let row = try DownloadRecord.fetchOne(db, key: id) {
                    if let name = row.fileName { files.append(name) }
                    try row.delete(db)
                }
            }
            return files
        }
    }

    public func removeAllDownloads() async throws -> [String] {
        try await writer.write { db in
            let files = try String.fetchAll(db, sql: "SELECT fileName FROM download WHERE fileName IS NOT NULL")
            try db.execute(sql: "DELETE FROM download")
            return files
        }
    }
}

/// A song waiting or failed in the download queue.
public struct DownloadQueueItem: Sendable, Hashable, FetchableRecord, Decodable {
    public var download: DownloadRecord
    public var track: TrackRecord
}

extension AppDatabase {
    /// What still has to come down (queued first, in order), then what failed.
    public func observeDownloadQueue() -> AsyncThrowingStream<[DownloadQueueItem], Error> {
        observe { db in
            let request = DownloadRecord
                .filter(Column("state") != DownloadRecord.State.done.rawValue)
                .including(required: DownloadRecord.track)
                .order(sql: "CASE download.state WHEN 'queued' THEN 0 ELSE 1 END, download.addedAt, download.rowid")
            return try DownloadQueueItem.fetchAll(db, request)
        }
    }
}

extension DownloadRecord {
    static let track = belongsTo(TrackRecord.self, using: ForeignKey(["trackId"], to: ["id"]))
}

public enum DownloadNaming {
    static let audioExtensions: Set<String> = ["flac", "mp3", "m4a", "aac", "alac", "opus", "ogg", "oga", "wav", "aif", "aiff", "m4b", "mka", "wma", "ape"]

    /// `<trackId>.<ext>`: the extension tells AVPlayer the format, so it comes from the server's file name when it has one.
    public static func fileName(trackId: String, suggested: String?, container: String?) -> String {
        let safeId = trackId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        var ext: String?
        if let suggested, let dot = suggested.lastIndex(of: "."), dot != suggested.index(before: suggested.endIndex) {
            ext = String(suggested[suggested.index(after: dot)...]).lowercased()
        }
        if ext == nil, let container {
            let parts = container.lowercased().split(separator: ",").map(String.init)
            ext = parts.first(where: audioExtensions.contains) ?? parts.first
        }
        return "\(safeId).\(ext ?? "mp3")"
    }
}
