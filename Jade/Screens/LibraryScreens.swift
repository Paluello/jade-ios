import SwiftUI
import JadeCore

/// Library: shortcuts on top (Liked, Artists, Albums), then the albums grid.
struct LibraryHomeView: View {
    @Environment(AppModel.self) private var model
    @State private var albums: [AlbumRecord] = []
    @State private var artistCount = 0
    @State private var likedCount = 0
    @State private var playlistCount = 0

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 0) {
                    shortcut("Playlist", systemImage: "music.note.list", count: playlistCount, route: .playlists)
                    Divider().padding(.leading, 52)
                    shortcut("Brani piaciuti", systemImage: "heart.fill", count: likedCount, route: .liked)
                    Divider().padding(.leading, 52)
                    shortcut("Artisti", systemImage: "music.mic", count: artistCount, route: .artists)
                    Divider().padding(.leading, 52)
                    shortcut("Album", systemImage: "square.stack.fill", count: albums.count, route: .albums)
                    Divider().padding(.leading, 52)
                    shortcut("Scaricati", systemImage: "arrow.down.circle.fill",
                             count: model.downloads.states.values.filter { $0 == .done }.count, route: .downloads)
                }
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("Aggiunti di recente").font(.title3.bold())
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(albums.prefix(40)) { album in
                        NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Libreria")
        .toolbar { SyncStatusItem() }
        .refreshable { model.syncInBackground() }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeRecentlyAddedAlbums(limit: 100_000) {
                    albums = value
                    artistCount = (try? database.artistCount()) ?? 0
                    likedCount = (try? database.likedCount()) ?? 0
                }
            } catch {}
        }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observePlaylists() { playlistCount = value.count }
            } catch {}
        }
    }

    private func shortcut(_ title: String, systemImage: String, count: Int, route: LibraryRoute) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 26)
                Text(title).font(.body)
                Spacer()
                if count > 0 { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ArtistsView: View {
    @Environment(AppModel.self) private var model
    @State private var artists: [ArtistRecord] = []
    @State private var filter = ""

    private var shown: [ArtistRecord] {
        filter.isEmpty ? artists : artists.filter { $0.name.localizedStandardContains(filter) }
    }

    var body: some View {
        List(shown) { artist in
            NavigationLink(value: artist) {
                HStack(spacing: 12) {
                    Artwork(itemId: artist.id, tag: artist.imageTag, cornerRadius: 22, pixelSize: 120).frame(width: 44)
                    Text(artist.name)
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $filter, prompt: "Filtra artisti")
        .overlay {
            if artists.isEmpty {
                ContentUnavailableView("Nessun artista", systemImage: "music.mic", description: Text("Compaiono qui dopo la prima sincronizzazione."))
            }
        }
        .navigationTitle("Artisti")
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeArtists() { artists = value }
            } catch {}
        }
    }
}

enum AlbumSort: String, CaseIterable, Identifiable {
    case recent = "Aggiunti di recente", title = "Titolo", artist = "Artista", year = "Anno"
    var id: String { rawValue }
}

struct AlbumsGridView: View {
    @Environment(AppModel.self) private var model
    @State private var albums: [AlbumRecord] = []
    @State private var sort: AlbumSort = .recent
    @State private var filter = ""

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]

    private var shown: [AlbumRecord] {
        let filtered = filter.isEmpty ? albums : albums.filter {
            $0.name.localizedStandardContains(filter) || ($0.albumArtistName ?? "").localizedStandardContains(filter)
        }
        switch sort {
        case .recent: return filtered
        case .title: return filtered.sorted { $0.sortName < $1.sortName }
        case .artist: return filtered.sorted { ($0.albumArtistName ?? "", $0.sortName) < ($1.albumArtistName ?? "", $1.sortName) }
        case .year: return filtered.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(shown) { album in
                    NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                }
            }
            .padding()
        }
        .searchable(text: $filter, prompt: "Filtra album")
        .navigationTitle("Album")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Ordina per", selection: $sort) {
                        ForEach(AlbumSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Label("Ordina", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeRecentlyAddedAlbums(limit: 100_000) { albums = value }
            } catch {}
        }
    }
}

struct LikedSongsView: View {
    @Environment(AppModel.self) private var model
    @State private var tracks: [TrackRecord] = []

    var body: some View {
        List {
            if !tracks.isEmpty {
                PlayButtons(tracks: tracks)
                    .listRowSeparator(.hidden)
            }
            ForEach(tracks) { track in
                TrackRow(track: track, queue: tracks, showsCover: true)
            }
        }
        .listStyle(.plain)
        .overlay {
            if tracks.isEmpty {
                ContentUnavailableView("Nessun brano piaciuto", systemImage: "heart",
                                       description: Text("Tieni premuto un brano e scegli Mi piace, oppure tocca il cuore nel player."))
            }
        }
        .navigationTitle("Brani piaciuti")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { DownloadButton(tracks: tracks) } }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeLikedTracks() { tracks = value }
            } catch {}
        }
    }
}

/// "Riproduci" and "Casuale", side by side, like Apple Music.
struct PlayButtons: View {
    @Environment(AppModel.self) private var model
    let tracks: [TrackRecord]

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.play(tracks)
            } label: {
                Label("Riproduci", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            Button {
                model.play(tracks, shuffled: true)
            } label: {
                Label("Casuale", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .font(.headline)
    }
}
