import Foundation
import GRDB

/// A small sample library for screenshots and demos (`-JadeDemo` launch argument). Never touches a server.
extension AppDatabase {
    public func seedDemoLibrary(now: Date = Date()) async throws {
        try await writer.write { db in
            let albums: [(String, String, String, Int, [String])] = [
                ("Stanze vuote", "Le Persiane", "smiths", 1986, ["Stanze vuote", "Lettera al sindaco", "Il tram delle sei", "Nessuno alla porta", "Giardini d'inverno", "Parole grosse", "Il ragazzo del bar", "Domenica lunga", "Lampioni", "Altre storie"]),
                ("Viste migliori", "Marea Bassa", "yellowhouse", 2021, ["Viste migliori", "Ponte basso", "Sabbia", "Fine estate"]),
                ("Montagna calda", "Vento Basso", "bigthief", 2022, ["Neve tardi", "Fiato corto", "Ruggine", "Certezze", "Montagna calda", "Fili d'erba", "Ultima corsa", "Curva stretta"]),
                ("Cella 12", "Tuono Gentile", "caparezza", 2017, ["Specchi rotti", "Cella 12", "Il peso del cielo", "Psiche a noleggio", "Biglietto di sola andata"]),
                ("Fischio", "Ottavio Riva", "brunori", 2020, ["Metà e metà", "Succede anche a noi", "Mia sorella Irene", "Senza fretta", "Oltre la siepe"]),
                ("Canzoni di cortile", "Gino Ferla", "jannacci", 1975, ["Tram numero nove", "Il sarto di via Sarpi", "La fabbrica di vetro", "Le scarpe di tela"]),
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
