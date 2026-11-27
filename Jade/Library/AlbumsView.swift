import SwiftUI
import JadeCore

/// All albums, or the albums of one artist when `artistId` is set.
struct AlbumsView: View {
    let database: AppDatabase
    let artistId: String?
    let title: String
    @State private var albums: [AlbumRecord] = []

    var body: some View {
        List(albums) { album in
            NavigationLink {
                AlbumDetailView(database: database, album: album)
            } label: {
                VStack(alignment: .leading) {
                    Text(album.name)
                    Text([album.albumArtistName, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if albums.isEmpty {
                ContentUnavailableView("Nessun album", systemImage: "square.stack")
            }
        }
        .navigationTitle(title)
        .task(id: artistId) {
            let stream = artistId.map { database.observeAlbums(ofArtist: $0) } ?? database.observeAlbums()
            do {
                for try await value in stream { albums = value }
            } catch {}
        }
    }
}
