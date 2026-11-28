import SwiftUI
import JadeCore

struct AlbumDetailView: View {
    @Environment(AppModel.self) private var model
    let album: AlbumRecord
    @State private var tracks: [TrackRecord] = []
    @State private var artist: ArtistRecord?

    private var hasDiscs: Bool { Set(tracks.compactMap(\.discNumber)).count > 1 }

    var body: some View {
        List {
            VStack(spacing: 14) {
                Artwork(itemId: album.id, tag: album.imageTag, cornerRadius: 12, pixelSize: 800)
                    .frame(maxWidth: 280)
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                VStack(spacing: 4) {
                    Text(album.name)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    // Looks like plain text; tapping it opens the artist.
                    if let artist {
                        Button {
                            model.pendingRoute = .artist(artist)
                        } label: {
                            Text(album.albumArtistName ?? artist.name).font(.title3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isLink)
                        .accessibilityHint("Apre la pagina dell'artista")
                    } else if let name = album.albumArtistName {
                        Text(name).font(.title3)
                    }
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                PlayButtons(tracks: tracks)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .padding(.bottom, 8)

            ForEach(tracks) { track in
                TrackRow(track: track, queue: tracks, leading: number(for: track))
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { DownloadButton(tracks: tracks) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") { model.playNext(tracks) }
                    Button("Aggiungi in coda", systemImage: "text.line.last.and.arrowtriangle.forward") { model.addToQueue(tracks) }
                } label: {
                    Label("Altro", systemImage: "ellipsis")
                }
                .disabled(tracks.isEmpty)
            }
        }
        .task(id: album.id) {
            guard let database = model.database else { return }
            artist = try? database.artist(forAlbum: album.id)
            do {
                for try await value in database.observeTracks(ofAlbum: album.id) { tracks = value }
            } catch {}
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let year = album.year { parts.append(String(year)) }
        if !tracks.isEmpty {
            parts.append(tracks.count == 1 ? "1 brano" : "\(tracks.count) brani")
            parts.append(Format.totalMinutes(tracks))
        }
        return parts.joined(separator: " · ")
    }

    private func number(for track: TrackRecord) -> String {
        guard let n = track.trackNumber else { return "" }
        if hasDiscs, let disc = track.discNumber { return "\(disc).\(n)" }
        return String(n)
    }
}

/// Artist: your most played songs first, then four albums, then the whole discography.
struct ArtistDetailView: View {
    @Environment(AppModel.self) private var model
    let artist: ArtistRecord
    @State private var albums: [AlbumRecord] = []
    @State private var looseTracks: [TrackRecord] = []
    @State private var topTracks: [TrackRecord] = []

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]

    /// Newest first, like the artist page in Apple Music.
    private var latestAlbums: [AlbumRecord] {
        albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    Artwork(itemId: artist.id, tag: artist.imageTag, cornerRadius: 60, pixelSize: 400).frame(width: 120)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(albums.count == 1 ? "1 album" : "\(albums.count) album").foregroundStyle(.secondary)
                        Button {
                            Task { await playAll(shuffled: true) }
                        } label: {
                            Label("Casuale", systemImage: "shuffle")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if !topTracks.isEmpty {
                    Text("I tuoi più ascoltati").font(.title3.bold())
                    VStack(spacing: 14) {
                        ForEach(Array(topTracks.enumerated()), id: \.element.id) { offset, track in
                            TrackRow(track: track, queue: topTracks, leading: String(offset + 1))
                        }
                    }
                }

                if !albums.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Album").font(.title3.bold())
                        Spacer()
                        if albums.count > 4 || !looseTracks.isEmpty {
                            NavigationLink("Vedi tutto", value: DiscographyRoute(artist: artist))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(latestAlbums.prefix(4)) { album in
                            NavigationLink(value: album) { AlbumCard(album: album, showsArtist: false) }.buttonStyle(.plain)
                        }
                    }
                }

                if albums.isEmpty && !looseTracks.isEmpty {
                    Text("Brani").font(.title3.bold())
                    VStack(spacing: 14) {
                        ForEach(looseTracks) { track in
                            TrackRow(track: track, queue: looseTracks, showsCover: true)
                        }
                    }
                }

                if albums.isEmpty && looseTracks.isEmpty {
                    ContentUnavailableView("Ancora niente qui", systemImage: "music.mic",
                                           description: Text("Gli album di \(artist.name) compaiono dopo la sincronizzazione."))
                }
            }
            .padding()
        }
        .navigationTitle(artist.name)
        .task(id: artist.id) {
            guard let database = model.database else { return }
            looseTracks = (try? database.looseTracks(ofArtist: artist.id)) ?? []
            do {
                for try await value in database.observeAlbums(ofArtist: artist.id) {
                    albums = value
                    topTracks = (try? database.topTracks(ofArtist: artist.id, limit: 10)) ?? []
                }
            } catch {}
        }
    }

    /// Every song of the artist: albums in order, then loose tracks.
    private func playAll(shuffled: Bool) async {
        guard let database = model.database else { return }
        var all: [TrackRecord] = []
        for album in albums { all += (try? database.tracks(ofAlbum: album.id)) ?? [] }
        all += looseTracks
        model.play(all, shuffled: shuffled)
    }
}

struct DiscographyRoute: Hashable { let artist: ArtistRecord }

/// Every album of the artist, then songs that belong to no album.
struct ArtistDiscographyView: View {
    @Environment(AppModel.self) private var model
    let artist: ArtistRecord
    @State private var albums: [AlbumRecord] = []
    @State private var looseTracks: [TrackRecord] = []

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) }) { album in
                        NavigationLink(value: album) { AlbumCard(album: album, showsArtist: false) }.buttonStyle(.plain)
                    }
                }
                if !looseTracks.isEmpty {
                    Text("Brani").font(.title3.bold())
                    VStack(spacing: 14) {
                        ForEach(looseTracks) { track in
                            TrackRow(track: track, queue: looseTracks, showsCover: true)
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Discografia")
        .task(id: artist.id) {
            guard let database = model.database else { return }
            looseTracks = (try? database.looseTracks(ofArtist: artist.id)) ?? []
            albums = (try? database.albums(ofArtist: artist.id)) ?? []
        }
    }
}
