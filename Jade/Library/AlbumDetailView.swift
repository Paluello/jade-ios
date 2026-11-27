import SwiftUI
import JadeCore

struct AlbumDetailView: View {
    let database: AppDatabase
    let album: AlbumRecord
    @State private var tracks: [TrackRecord] = []

    var body: some View {
        List {
            Section {
                ForEach(tracks) { track in
                    HStack {
                        Text(track.trackNumber.map(String.init) ?? "")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 24, alignment: .trailing)
                        VStack(alignment: .leading) {
                            Text(track.name)
                            if let artists = track.artistNames, artists != album.albumArtistName {
                                Text(artists).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(Self.duration(track.durationSeconds))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text([album.albumArtistName, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
            }
        }
        .navigationTitle(album.name)
        .task(id: album.id) {
            do {
                for try await value in database.observeTracks(ofAlbum: album.id) { tracks = value }
            } catch {}
        }
    }

    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
