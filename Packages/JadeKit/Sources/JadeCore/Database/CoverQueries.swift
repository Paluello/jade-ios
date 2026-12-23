import Foundation
import GRDB

/// Which covers belong on the device.
extension AppDatabase {
    /// Everything in the library that has an image, albums first.
    public func coverRefs() async throws -> [CoverRef] {
        try await writer.read { db in
            try ["album", "playlist", "artist"].flatMap { table in
                try Row.fetchAll(db, sql: "SELECT id, imageTag FROM \(table) WHERE imageTag IS NOT NULL ORDER BY sortName")
                    .map { CoverRef(itemId: $0["id"], tag: $0["imageTag"]) }
            }
        }
    }

    /// The albums of the songs downloaded or on their way.
    public func downloadedCoverRefs() async throws -> [CoverRef] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, imageTag FROM album WHERE imageTag IS NOT NULL AND id IN (
                    SELECT track.albumId FROM track JOIN download ON download.trackId = track.id)
                ORDER BY sortName
                """).map { CoverRef(itemId: $0["id"], tag: $0["imageTag"]) }
        }
    }
}
