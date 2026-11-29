import Foundation
import GRDB

/// A small sample library for screenshots and demos (`-JadeDemo` launch argument). Never touches a server.
extension AppDatabase {
    public func seedDemoLibrary(now: Date = Date()) async throws {
        try await writer.write { db in
            let albums: [(String, String, String, Int, [String])] = [
                ("The Queen Is Dead", "The Smiths", "smiths", 1986, ["The Queen Is Dead", "Frankly, Mr. Shankly", "I Know It's Over", "Never Had No One Ever", "Cemetry Gates", "Bigmouth Strikes Again", "The Boy with the Thorn in His Side", "Vicar in a Tutu", "There Is a Light That Never Goes Out", "Some Girls Are Bigger Than Others"]),
                ("Better Views", "Yellow House", "yellowhouse", 2021, ["[Brano 1]", "[Brano 2]", "[Brano 3]", "[Brano 4]"]),
                ("Dragon New Warm Mountain I Believe in You", "Big Thief", "bigthief", 2022, ["Change", "Time Escaping", "Spud Infinity", "Certainty", "Dragon New Warm Mountain I Believe in You", "Sparrow", "Little Things", "Heavy Bend"]),
                ("Prisoner 709", "Caparezza", "caparezza", 2017, ["Prosopagno sia!", "Prisoner 709", "La caduta di Atlante", "Forever Jung", "Il testo che avrei voluto scrivere"]),
                ("Cip!", "Brunori Sas", "brunori", 2020, ["Il mondo si divide", "Capita così", "Mio fratello Alessandro", "Anche senza di noi", "Al di là dell'amore"]),
                ("Grandi successi", "Enzo Jannacci", "jannacci", 1975, ["Vengo anch'io. No, tu no", "Ho visto un re", "Vincenzina e la fabbrica", "El portava i scarp del tennis"]),
            ]
            var trackIndex = 0
            for (offset, album) in albums.enumerated() {
                let (title, artist, key, year, tracks) = album
                try ArtistRecord(id: "demo-ar-\(key)", name: artist, sortName: artist.lowercased()).upsert(db)
                let albumId = "demo-al-\(key)"
                try AlbumRecord(id: albumId, name: title, sortName: title.lowercased(), albumArtistId: "demo-ar-\(key)",
                                albumArtistName: artist, year: year, dateCreated: now.addingTimeInterval(Double(-offset) * 86_400)).upsert(db)
                for (n, name) in tracks.enumerated() {
                    trackIndex += 1
                    try TrackRecord(id: "demo-t-\(trackIndex)", name: name, albumId: albumId, albumArtistName: artist, artistNames: artist,
                                    discNumber: 1, trackNumber: n + 1, durationSeconds: Double(150 + (trackIndex * 37) % 180),
                                    isFavorite: trackIndex % 4 == 0).upsert(db)
                }
            }
            for (i, trackId) in ["demo-t-3", "demo-t-17", "demo-t-24", "demo-t-12"].enumerated() {
                try db.execute(sql: "INSERT INTO play (trackId, playedAt, endedAt, counted, sentToJellyfin, sentToServer) VALUES (?, ?, ?, 1, 1, 1)",
                               arguments: [trackId, now.addingTimeInterval(Double(-i) * 3600), now.addingTimeInterval(Double(-i) * 3600 + 200)])
            }
        }
    }
}
