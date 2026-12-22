import SwiftUI
import JadeCore

/// A cover from Jellyfin, with a quiet placeholder while it loads or when there is none.
struct Artwork: View {
    @Environment(AppModel.self) private var model
    let itemId: String?
    let tag: String?
    var cornerRadius: CGFloat = 8
    var pixelSize = 400

    var body: some View {
        placeholderColor
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: model.coverURL(itemId: itemId, tag: tag, size: pixelSize)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if AppModel.isDemo {
                        DemoArt(id: itemId ?? "")
                    } else {
                        Image(systemName: "music.note")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }

    /// A muted colour picked from the id, so covers stay distinguishable while loading or when missing.
    private var placeholderColor: Color { Self.color(for: itemId ?? "") }

    static func color(for id: String, offset: Int = 0) -> Color {
        let palette: [Color] = [
            Color(red: 0.31, green: 0.43, blue: 0.48), Color(red: 0.79, green: 0.64, blue: 0.15),
            Color(red: 0.71, green: 0.33, blue: 0.24), Color(red: 0.18, green: 0.24, blue: 0.27),
            Color(red: 0.85, green: 0.70, blue: 0.43), Color(red: 0.63, green: 0.32, blue: 0.18),
            Color(red: 0.42, green: 0.31, blue: 0.44), Color(red: 0.05, green: 0.42, blue: 0.32),
        ]
        let sum = id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[(sum + offset) % palette.count]
    }
}

/// Abstract cover art for the demo library (screenshots and the website), so no real artwork is needed.
/// Saturated colours and a different composition for each id, so a shelf of covers looks varied.
/// The same rules are in the Android app, so both draw the same cover for the same id.
struct DemoArt: View {
    let id: String

    private static let palette: [(Color, Color)] = [
        (Color(red: 1.00, green: 0.79, blue: 0.24), Color(red: 0.08, green: 0.08, blue: 0.08)),
        (Color(red: 0.15, green: 0.28, blue: 1.00), Color(red: 1.00, green: 0.44, blue: 0.71)),
        (Color(red: 0.95, green: 0.22, blue: 0.17), Color(red: 0.96, green: 0.92, blue: 0.84)),
        (Color(red: 0.71, green: 0.95, blue: 0.29), Color(red: 0.15, green: 0.28, blue: 1.00)),
        (Color(red: 1.00, green: 0.44, blue: 0.71), Color(red: 1.00, green: 0.79, blue: 0.24)),
        (Color(red: 0.07, green: 0.71, blue: 0.65), Color(red: 1.00, green: 0.48, blue: 0.10)),
        (Color(red: 0.48, green: 0.23, blue: 1.00), Color(red: 0.71, green: 0.95, blue: 0.29)),
        (Color(red: 1.00, green: 0.48, blue: 0.10), Color(red: 0.08, green: 0.08, blue: 0.08)),
        (Color(red: 0.96, green: 0.92, blue: 0.84), Color(red: 0.95, green: 0.22, blue: 0.17)),
        (Color(red: 0.08, green: 0.08, blue: 0.08), Color(red: 1.00, green: 0.79, blue: 0.24)),
    ]
    private static let letters = Array("AJMRSKOWEZ")

    static func seed(_ id: String) -> Int {
        id.unicodeScalars.reduce(0) { ($0 &* 59 &+ Int($1.value)) & 0xFFFF }
    }

    var body: some View {
        let seed = Self.seed(id)
        let colors = Self.palette[seed % Self.palette.count]
        let bg = colors.0
        let fg = colors.1
        let shape = (seed >> 4) % 6
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                bg
                switch shape {
                case 0: // a sun over the horizon
                    Circle().fill(fg).frame(width: s * 0.5).offset(y: -s * 0.08)
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        fg.frame(height: s * 0.3)
                    }
                case 1: // a grid of dots
                    VStack(spacing: s * 0.09) {
                        ForEach(0..<4, id: \.self) { _ in
                            HStack(spacing: s * 0.09) {
                                ForEach(0..<4, id: \.self) { _ in
                                    Circle().fill(fg).frame(width: s * 0.13, height: s * 0.13)
                                }
                            }
                        }
                    }
                case 2: // one big letter
                    Text(String(Self.letters[seed % Self.letters.count]))
                        .font(.system(size: s * 0.95, weight: .black))
                        .foregroundStyle(fg)
                        .offset(x: s * 0.12, y: s * 0.1)
                case 3: // rings from a corner
                    ForEach(1..<6, id: \.self) { i in
                        Circle()
                            .stroke(fg, lineWidth: s * 0.055)
                            .frame(width: s * 0.36 * CGFloat(i), height: s * 0.36 * CGFloat(i))
                    }
                    .offset(x: -s * 0.5, y: s * 0.5)
                case 4: // slanted stripes
                    HStack(spacing: s * 0.07) {
                        ForEach(0..<10, id: \.self) { _ in
                            fg.frame(width: s * 0.07)
                        }
                    }
                    .frame(width: s * 1.6, height: s * 1.6)
                    .rotationEffect(.degrees(35))
                default: // a quarter circle
                    Circle().fill(fg).frame(width: s * 1.5, height: s * 1.5).offset(x: s * 0.5, y: s * 0.5)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }
}

/// Square album cover with title and artist underneath, as in the Library grid.
struct AlbumCard: View {
    let album: AlbumRecord
    var showsArtist = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Artwork(itemId: album.id, tag: album.imageTag)
            Text(album.name)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            if showsArtist, let artist = album.albumArtistName {
                Text(artist)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if let year = album.year {
                Text(String(year)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Horizontal shelf of album cards, used on Home.
struct AlbumShelf: View {
    let title: String
    let albums: [AlbumRecord]
    var cardWidth: CGFloat = 150

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.title3.bold())
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(albums) { album in
                            NavigationLink(value: album) {
                                AlbumCard(album: album).frame(width: cardWidth)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}

/// One song in a list: tap plays it within `queue`. Long press for every action;
/// in lists, swipe left to like and swipe right to play it next or add it to the queue.
struct TrackRow: View {
    @Environment(AppModel.self) private var model
    let track: TrackRecord
    let queue: [TrackRecord]
    var showsCover = false
    var leading: String?
    /// Swipe to like / queue. Off in the queue itself, where swiping removes.
    var swipes = true
    /// Second line instead of the artists (e.g. "Album · Artist" for songs shown on their own).
    var subtitle: String?
    /// A "…" button with the song's actions, for rows shown as singles.
    var showsMore = false
    /// Tapping the row: plays `queue` from this song unless set.
    var onTap: (() -> Void)?
    /// A small label after the title, such as "Nel testo" for songs found inside their lyrics.
    var tag: String?
    /// A third line in the accent colour, such as why a mix picked the song.
    var note: String?
    /// "Non mi interessa" in the context menu, for suggested songs (`true`: the whole artist).
    var onHide: ((_ wholeArtist: Bool) -> Void)?

    var body: some View {
        let downloadState = model.downloads.states[track.id]
        let playable = model.isPlayable(track)
        Button {
            guard playable else { return }
            if let onTap { onTap() } else { model.play(queue, startAt: queue.firstIndex(of: track) ?? 0) }
        } label: {
            HStack(spacing: 12) {
                if showsCover {
                    Artwork(itemId: track.albumId, tag: nil, cornerRadius: 4, pixelSize: 120).frame(width: 44)
                } else if let leading {
                    Text(leading)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 22, alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.name)
                            .foregroundStyle(model.player.current?.id == track.id ? Color.accentColor : .primary)
                            .lineLimit(1)
                        if let tag {
                            Text(tag)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                                .fixedSize()
                        }
                    }
                    if let line = subtitle ?? track.artistNames ?? track.albumArtistName {
                        Text(line).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let note {
                        Text(note).font(.caption).foregroundStyle(Color.accentColor).lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                if track.isFavorite {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Piaciuto")
                }
                if downloadState == .done {
                    Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Scaricato")
                } else if downloadState == .queued {
                    ProgressView(value: model.downloads.progress[track.id] ?? 0)
                        .progressViewStyle(.circular).controlSize(.mini)
                        .accessibilityLabel("In download")
                }
                Text(Format.duration(track.durationSeconds))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            // Offline, songs not on the device are greyed out.
            .opacity(playable ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .modifier(MoreMenu(track: track, enabled: showsMore))
        .contextMenu {
            TrackActions(track: track)
            if let onHide {
                Section {
                    Button("Non mi interessa questo brano", systemImage: "hand.thumbsdown") { onHide(false) }
                    if let artist = track.albumArtistName ?? track.artistNames {
                        Button("Non suggerirmi più \(artist)", systemImage: "person.slash") { onHide(true) }
                    }
                }
            }
        }
        .modifier(TrackSwipes(track: track, enabled: swipes))
    }
}

/// Puts a "…" menu next to the row (outside its button, so the two taps never mix).
private struct MoreMenu: ViewModifier {
    let track: TrackRecord
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            HStack(spacing: 4) {
                content
                Menu {
                    TrackActions(track: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Altre azioni")
            }
        } else {
            content
        }
    }
}

private struct TrackSwipes: ViewModifier {
    @Environment(AppModel.self) private var model
    let track: TrackRecord
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            swiping(content)
        } else {
            content
        }
    }

    private func swiping(_ content: Content) -> some View {
        content
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { model.playNext([track]) } label: { Label("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tint(.jade)
            Button { model.addToQueue([track]) } label: { Label("In coda", systemImage: "text.line.last.and.arrowtriangle.forward") }
                .tint(.indigo)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button { Task { await model.toggleFavorite(track) } } label: {
                Label(track.isFavorite ? String(localized: "Non mi piace più") : String(localized: "Mi piace"), systemImage: track.isFavorite ? "heart.slash.fill" : "heart.fill")
            }
            .tint(.pink)
        }
    }
}

/// Everything you can do with a song: the long-press menu, also used by the player.
struct TrackActions: View {
    @Environment(AppModel.self) private var model
    let track: TrackRecord
    var showsNavigation = true

    var body: some View {
        let state = model.downloads.states[track.id]
        Section {
            Button("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") { model.playNext([track]) }
            Button("Aggiungi in coda", systemImage: "text.line.last.and.arrowtriangle.forward") { model.addToQueue([track]) }
            if !model.isOffline {
                Button("Avvia radio", systemImage: "dot.radiowaves.left.and.right") {
                    Task { await model.startRadio(.track(track)) }
                }
            }
        }
        Section {
            Button(track.isFavorite ? String(localized: "Non mi piace più") : String(localized: "Mi piace"), systemImage: track.isFavorite ? "heart.slash" : "heart") {
                Task { await model.toggleFavorite(track) }
            }
            if state == nil || state == .failed {
                Button("Scarica", systemImage: "arrow.down.circle") { model.downloads.download([track]) }
            } else {
                Button(state == .done ? String(localized: "Rimuovi download") : String(localized: "Annulla download"), systemImage: "trash", role: .destructive) {
                    model.downloads.remove([track])
                }
            }
        }
        if showsNavigation {
            Section {
                if track.albumId != nil {
                    Button("Vai all'album", systemImage: "square.stack") { model.openAlbum(of: track) }
                }
                Button("Vai all'artista", systemImage: "music.mic") { model.openArtist(of: track) }
            }
        }
    }
}

/// Download control for a group of songs (album, playlist, liked songs).
struct DownloadButton: View {
    @Environment(AppModel.self) private var model
    let tracks: [TrackRecord]

    var body: some View {
        switch model.downloads.state(of: tracks) {
        case .none:
            Button { model.downloads.download(tracks) } label: { Label("Scarica", systemImage: "arrow.down.circle") }
                .disabled(tracks.isEmpty)
        case .downloading:
            Menu {
                Button("Annulla download", systemImage: "xmark", role: .destructive) { model.downloads.remove(tracks) }
            } label: {
                Label("Download in corso", systemImage: "arrow.down.circle.dotted")
            }
        case .done:
            Menu {
                Button("Rimuovi download", systemImage: "trash", role: .destructive) { model.downloads.remove(tracks) }
            } label: {
                Label("Scaricato", systemImage: "arrow.down.circle.fill")
            }
        }
    }
}

enum Format {
    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func totalMinutes(_ tracks: [TrackRecord]) -> String {
        let minutes = Int((tracks.compactMap(\.durationSeconds).reduce(0, +) / 60).rounded())
        return String(localized: "\(minutes) min")
    }
}

/// Destinations shared by every tab's navigation stack.
struct LibraryDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content
            .navigationDestination(for: AlbumRecord.self) { AlbumDetailView(album: $0) }
            .navigationDestination(for: ArtistRecord.self) { ArtistDetailView(artist: $0) }
            .navigationDestination(for: PlaylistRecord.self) { PlaylistDetailView(playlist: $0) }
            .navigationDestination(for: DiscographyRoute.self) { ArtistDiscographyView(artist: $0.artist) }
            .navigationDestination(for: HomeMix.self) { MixDetailView(mix: $0) }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .artists: ArtistsView()
                case .albums: AlbumsGridView()
                case .liked: LikedSongsView()
                case .playlists: PlaylistsView()
                case .downloads: DownloadsView()
                case .downloadQueue: DownloadQueueView()
                case .requests: RequestsView()
                }
            }
            .navigationDestination(for: OnlineSearchRoute.self) { OnlineSearchView(query: $0.query) }
            .navigationDestination(for: CatalogAlbumRoute.self) { OnlineAlbumView(route: $0) }
            .navigationDestination(for: CatalogArtistRoute.self) { OnlineArtistView(route: $0) }
            .navigationDestination(for: RequestRoute.self) { RequestDetailView(route: $0) }
    }
}

enum LibraryRoute: Hashable {
    case artists, albums, liked, playlists, downloads, downloadQueue, requests
}

extension View {
    func libraryDestinations() -> some View { modifier(LibraryDestinations()) }
}
