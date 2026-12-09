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
                    if !model.isOffline {
                        Button("Avvia radio", systemImage: "dot.radiowaves.left.and.right") {
                            Task { await model.startRadio(.album(album)) }
                        }
                    }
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
            parts.append(tracks.count == 1 ? String(localized: "1 brano") : String(localized: "\(tracks.count) brani"))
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

/// Artist, Spotify style: a big photo with the name over it, your most played songs as singles,
/// four albums, then the whole discography.
struct ArtistDetailView: View {
    @Environment(AppModel.self) private var model
    let artist: ArtistRecord
    @State private var albums: [AlbumRecord] = []
    @State private var looseTracks: [TrackRecord] = []
    @State private var topTracks: [TrackRecord] = []

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]
    private let heroHeight: CGFloat = 380

    /// Newest first, like the artist page in Apple Music.
    private var latestAlbums: [AlbumRecord] {
        albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    private var albumNames: [String: String] {
        Dictionary(albums.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                hero

                if !topTracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Brani più ascoltati").font(.title3.bold())
                        VStack(spacing: 0) {
                            ForEach(topTracks) { track in
                                TrackRow(track: track, queue: topTracks, showsCover: true,
                                         subtitle: subtitle(for: track), showsMore: true)
                                    .padding(.vertical, 8)
                                if track.id != topTracks.last?.id { Divider().padding(.leading, 56) }
                            }
                        }
                    }
                    .padding(.horizontal)
                }

                if !albums.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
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
                    .padding(.horizontal)
                }

                if albums.isEmpty && !looseTracks.isEmpty && topTracks.isEmpty {
                    VStack(spacing: 14) {
                        ForEach(looseTracks) { track in
                            TrackRow(track: track, queue: looseTracks, showsCover: true, showsMore: true)
                        }
                    }
                    .padding(.horizontal)
                }

                if albums.isEmpty && looseTracks.isEmpty {
                    ContentUnavailableView("Ancora niente qui", systemImage: "music.mic",
                                           description: Text("Gli album di \(artist.name) compaiono dopo la sincronizzazione."))
                }
            }
            .padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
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

    /// The photo fills the width and stretches when pulled down; the name sits on it, play buttons beside.
    private var hero: some View {
        GeometryReader { geo in
            let pull = max(geo.frame(in: .scrollView).minY, 0)
            ZStack(alignment: .bottomLeading) {
                Color(white: 0.12)
                AsyncImage(url: model.coverURL(itemId: artist.id, tag: artist.imageTag, size: 1200)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if AppModel.isDemo {
                        DemoArt(id: artist.id)
                    } else {
                        Image(systemName: "music.mic").font(.system(size: 60)).foregroundStyle(.white.opacity(0.3))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: geo.size.width, height: heroHeight + pull)
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.15), .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(artist.name)
                            .font(.system(size: 44, weight: .heavy))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                        Text(albums.count == 1 ? String(localized: "1 album") : String(localized: "\(albums.count) album"))
                            .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer(minLength: 12)
                    if !model.isOffline {
                        Button {
                            Task { await model.startRadio(.artist(artist)) }
                        } label: {
                            Image(systemName: "dot.radiowaves.left.and.right").font(.title3.weight(.semibold)).foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Avvia radio")
                    }
                    Button {
                        Task { await playAll(shuffled: true) }
                    } label: {
                        Image(systemName: "shuffle").font(.title3.weight(.semibold)).foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Casuale")
                    Button {
                        Task { await playAll(shuffled: false) }
                    } label: {
                        Image(systemName: "play.fill").font(.title2).foregroundStyle(.black)
                            .frame(width: 56, height: 56)
                            .background(Circle().fill(Color.jade))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Riproduci")
                }
                .padding(.horizontal)
                .padding(.bottom, 18)
            }
            .frame(width: geo.size.width, height: heroHeight + pull)
            .offset(y: -pull)
        }
        .frame(height: heroHeight)
    }

    private func subtitle(for track: TrackRecord) -> String {
        let album = track.albumId.flatMap { albumNames[$0] } ?? String(localized: "Singolo")
        return "\(album) · \(track.artistNames ?? track.albumArtistName ?? artist.name)"
    }

    /// Every song of the artist: top songs order is not used here, albums in order then loose tracks.
    private func playAll(shuffled: Bool) async {
        guard let database = model.database else { return }
        var all: [TrackRecord] = []
        for album in latestAlbums.reversed() { all += (try? database.tracks(ofAlbum: album.id)) ?? [] }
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
