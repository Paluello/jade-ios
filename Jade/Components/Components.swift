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
    private var placeholderColor: Color {
        let palette: [Color] = [
            Color(red: 0.31, green: 0.43, blue: 0.48), Color(red: 0.79, green: 0.64, blue: 0.15),
            Color(red: 0.71, green: 0.33, blue: 0.24), Color(red: 0.18, green: 0.24, blue: 0.27),
            Color(red: 0.85, green: 0.70, blue: 0.43), Color(red: 0.63, green: 0.32, blue: 0.18),
            Color(red: 0.42, green: 0.31, blue: 0.44), Color(red: 0.05, green: 0.42, blue: 0.32),
        ]
        let sum = (itemId ?? "").unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[sum % palette.count]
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

/// One song in a list: tap plays it within `queue`.
struct TrackRow: View {
    @Environment(AppModel.self) private var model
    let track: TrackRecord
    let queue: [TrackRecord]
    var showsCover = false
    var leading: String?

    var body: some View {
        Button {
            model.play(queue, startAt: queue.firstIndex(of: track) ?? 0)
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
                    Text(track.name)
                        .foregroundStyle(model.player.current?.id == track.id ? Color.accentColor : .primary)
                        .lineLimit(1)
                    if let artists = track.artistNames ?? track.albumArtistName {
                        Text(artists).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if track.isFavorite {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Piaciuto")
                }
                Text(Format.duration(track.durationSeconds))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(track.isFavorite ? "Non mi piace più" : "Mi piace", systemImage: track.isFavorite ? "heart.slash" : "heart") {
                Task { await model.toggleFavorite(track) }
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
        return "\(minutes) min"
    }
}

/// Destinations shared by every tab's navigation stack.
struct LibraryDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content
            .navigationDestination(for: AlbumRecord.self) { AlbumDetailView(album: $0) }
            .navigationDestination(for: ArtistRecord.self) { ArtistDetailView(artist: $0) }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .artists: ArtistsView()
                case .albums: AlbumsGridView()
                case .liked: LikedSongsView()
                }
            }
    }
}

enum LibraryRoute: Hashable {
    case artists, albums, liked
}

extension View {
    func libraryDestinations() -> some View { modifier(LibraryDestinations()) }
}
