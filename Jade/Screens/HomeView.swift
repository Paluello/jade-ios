import SwiftUI
import JadeCore
import JadeServerKit

/// Home: a clean mix in the Spotify spirit. Shortcuts, today's mix big with the other mixes under it,
/// recently played, recently added.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var recentlyPlayed: [AlbumRecord] = []
    @State private var recentlyAdded: [AlbumRecord] = []
    @State private var downloadedAlbums: [AlbumRecord] = []
    @State private var mixes: [HomeMix] = []
    @State private var learning = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.isOffline {
                    offlineBanner
                    AlbumShelf(title: String(localized: "Sul dispositivo"), albums: downloadedAlbums, cardWidth: 160)
                    if downloadedAlbums.isEmpty {
                        ContentUnavailableView("Niente da ascoltare offline", systemImage: "wifi.slash",
                                               description: Text("Quando torni online, scarica album e playlist con il tasto Scarica: qui li ritrovi anche senza connessione."))
                    }
                } else {
                    shortcuts
                    if learning && mixes.isEmpty { LearningCard() }
                    MixesSection(mixes: mixes, reload: loadMixes)
                    AlbumShelf(title: String(localized: "Ascoltati di recente"), albums: recentlyPlayed, cardWidth: 160)
                    AlbumShelf(title: String(localized: "Aggiunti di recente"), albums: recentlyAdded, cardWidth: 130)
                }
                if !model.isOffline && recentlyPlayed.isEmpty && recentlyAdded.isEmpty {
                    ContentUnavailableView("La libreria si sta caricando", systemImage: "music.note.house",
                                           description: Text("Gli album compaiono qui appena finisce la prima sincronizzazione."))
                }
            }
            .padding(.vertical)
        }
        .navigationTitle(greeting)
        .toolbar {
            SyncStatusItem()
            ToolbarItem(placement: .topBarTrailing) { DownloadsToolbarButton() }
        }
        .refreshable {
            model.syncInBackground()
            await loadMixes()
        }
        // Again when the server connects, the app goes online, or the first sync fills the library.
        .task(id: "\(model.jadeServer.isConnected)-\(model.isOffline)-\(recentlyAdded.isEmpty)") { await loadMixes() }
        .animation(.default, value: model.isOffline)
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeDownloadedAlbums() { downloadedAlbums = value }
            } catch {}
        }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeRecentlyPlayedAlbums(limit: 12) { recentlyPlayed = value }
            } catch {}
        }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeRecentlyAddedAlbums(limit: 16) { recentlyAdded = value }
            } catch {}
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "airplane").font(.title3).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sei offline").font(.headline)
                Text("Ascolti la musica scaricata sul dispositivo.").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            NavigationLink(value: LibraryRoute.downloads) {
                Text("Tutti").font(.subheadline.weight(.semibold))
            }
        }
        .padding(14)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal)
    }

    private var shortcuts: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            NavigationLink(value: LibraryRoute.liked) { ShortcutTile(title: String(localized: "Brani piaciuti"), systemImage: "heart.fill") }
            NavigationLink(value: LibraryRoute.albums) { ShortcutTile(title: String(localized: "Album"), systemImage: "square.stack.fill") }
            NavigationLink(value: LibraryRoute.artists) { ShortcutTile(title: String(localized: "Artisti"), systemImage: "music.mic") }
            Button {
                Task { await shuffleAll() }
            } label: {
                ShortcutTile(title: String(localized: "Casuale"), systemImage: "shuffle")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    private var greeting: String {
        // The demo's mix of today is an evening one: the greeting goes with it (screenshots).
        if AppModel.isDemo { return String(localized: "Buonasera") }
        return switch Calendar.current.component(.hour, from: Date()) {
        case 5..<13: String(localized: "Buongiorno")
        case 13..<18: String(localized: "Buon pomeriggio")
        default: String(localized: "Buonasera")
        }
    }

    /// The mixes of "Per te": Jade-Server's, or made on the device without it. Offline there are none.
    private func loadMixes() async {
        let result = await model.loadHomeMixes()
        mixes = result.mixes
        learning = result.learning
    }

    /// Shuffles the whole library (a random sample, so huge libraries start instantly).
    private func shuffleAll() async {
        guard let tracks = try? model.database?.randomTracks(limit: 200), !tracks.isEmpty else { return }
        model.play(tracks)
    }
}

struct ShortcutTile: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }
}
