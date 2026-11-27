import SwiftUI
import JadeCore

struct ArtistsView: View {
    let database: AppDatabase
    @State private var artists: [ArtistRecord] = []

    var body: some View {
        List(artists) { artist in
            NavigationLink(artist.name) {
                AlbumsView(database: database, artistId: artist.id, title: artist.name)
            }
        }
        .overlay {
            if artists.isEmpty {
                ContentUnavailableView("Nessun artista", systemImage: "music.mic", description: Text("La libreria compare qui dopo la prima sincronizzazione."))
            }
        }
        .navigationTitle("Artisti")
        .task {
            do {
                for try await value in database.observeArtists() { artists = value }
            } catch {}
        }
    }
}
