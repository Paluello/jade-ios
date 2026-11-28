import SwiftUI
import JadeCore

struct PlaylistsView: View {
    @Environment(AppModel.self) private var model
    @State private var playlists: [PlaylistRecord] = []

    var body: some View {
        List(playlists) { playlist in
            NavigationLink(value: playlist) { PlaylistRow(playlist: playlist) }
        }
        .listStyle(.plain)
        .overlay {
            if playlists.isEmpty {
                ContentUnavailableView("Nessuna playlist", systemImage: "music.note.list",
                                       description: Text("Le playlist che crei in Jellyfin compaiono qui dopo la sincronizzazione."))
            }
        }
        .navigationTitle("Playlist")
        .refreshable { model.syncInBackground() }
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observePlaylists() { playlists = value }
            } catch {}
        }
    }
}

struct PlaylistRow: View {
    let playlist: PlaylistRecord

    var body: some View {
        HStack(spacing: 12) {
            Artwork(itemId: playlist.id, tag: playlist.imageTag, cornerRadius: 6, pixelSize: 120).frame(width: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).lineLimit(1)
                Text(playlist.trackCount == 1 ? "1 brano" : "\(playlist.trackCount) brani")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var model
    let playlist: PlaylistRecord
    @State private var tracks: [TrackRecord] = []

    var body: some View {
        List {
            VStack(spacing: 14) {
                Artwork(itemId: playlist.id, tag: playlist.imageTag, cornerRadius: 12, pixelSize: 800)
                    .frame(maxWidth: 260)
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                VStack(spacing: 4) {
                    Text(playlist.name).font(.title2.bold()).multilineTextAlignment(.center)
                    if !tracks.isEmpty {
                        Text("\(tracks.count == 1 ? "1 brano" : "\(tracks.count) brani") · \(Format.totalMinutes(tracks))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                PlayButtons(tracks: tracks)
            }
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .padding(.bottom, 8)

            // A song can appear twice in a playlist, so rows are keyed by position.
            ForEach(Array(tracks.enumerated()), id: \.offset) { offset, track in
                TrackRow(track: track, queue: tracks, showsCover: true) { model.play(tracks, startAt: offset) }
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
        .task(id: playlist.id) {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeTracks(ofPlaylist: playlist.id) { tracks = value }
            } catch {}
        }
    }
}

/// Songs kept on the device: what plays with no connection.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var tracks: [TrackRecord] = []

    var body: some View {
        let downloads = model.downloads
        List {
            if downloads.activeCount > 0 || downloads.failedCount > 0 {
                Section {
                    if downloads.activeCount > 0 {
                        Label("\(downloads.activeCount) in download", systemImage: "arrow.down.circle.dotted")
                    }
                    if downloads.failedCount > 0 {
                        Button {
                            downloads.retryFailed()
                        } label: {
                            Label("\(downloads.failedCount) non riusciti, riprova", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
            if !tracks.isEmpty {
                PlayButtons(tracks: tracks).listRowSeparator(.hidden)
            }
            ForEach(tracks) { track in
                TrackRow(track: track, queue: tracks, showsCover: true)
            }
        }
        .listStyle(.plain)
        .overlay {
            if tracks.isEmpty && downloads.activeCount == 0 {
                ContentUnavailableView("Niente di scaricato", systemImage: "arrow.down.circle",
                                       description: Text("Scarica album, playlist o singoli brani per ascoltarli senza connessione."))
            }
        }
        .navigationTitle("Scaricati")
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeDownloadedTracks() { tracks = value }
            } catch {}
        }
    }
}

/// Top-right on Home: opens the download progress. While songs are coming down, a yellow badge counts them
/// (no ring, so it never looks like a loading spinner).
struct DownloadsToolbarButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let downloads = model.downloads
        NavigationLink(value: LibraryRoute.downloadQueue) {
            Image(systemName: "arrow.down.to.line")
                .font(.body.weight(.semibold))
                .overlay(alignment: .topTrailing) {
                    if downloads.activeCount > 0 {
                        Text(downloads.activeCount > 99 ? "99+" : "\(downloads.activeCount)")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(Color.jade))
                            .offset(x: 10, y: -8)
                    }
                }
        }
        .accessibilityLabel(downloads.activeCount > 0 ? "Download, \(downloads.activeCount) in corso" : "Download")
    }
}

/// Download progress: what is coming down now, what waits, what failed. Finished songs are in Scaricati.
struct DownloadQueueView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [DownloadQueueItem] = []

    var body: some View {
        let downloads = model.downloads
        let queued = items.filter { $0.download.state == .queued }
        let failed = items.filter { $0.download.state == .failed }
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(queued.isEmpty ? "Nessun download in corso" : "\(queued.count) da scaricare")
                            .font(.headline)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: downloads.downloadedBytes, countStyle: .file))
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    if !queued.isEmpty {
                        ProgressView(value: downloads.overallProgress)
                        if model.isOffline {
                            Label("In pausa: riprende da solo quando torni online", systemImage: "wifi.slash")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                NavigationLink(value: LibraryRoute.downloads) {
                    Label("Scaricati (\(downloads.doneCount))", systemImage: "arrow.down.circle.fill")
                }
            }

            if !queued.isEmpty {
                Section("In corso") {
                    ForEach(queued, id: \.track.id) { item in
                        DownloadQueueRow(track: item.track, progress: downloads.progress[item.track.id])
                            .swipeActions {
                                Button("Annulla", role: .destructive) { downloads.remove([item.track]) }
                            }
                    }
                }
            }

            if !failed.isEmpty {
                Section {
                    ForEach(failed, id: \.track.id) { item in
                        DownloadQueueRow(track: item.track, progress: nil, error: item.download.error)
                            .swipeActions {
                                Button("Rimuovi", role: .destructive) { downloads.remove([item.track]) }
                            }
                    }
                } header: {
                    HStack {
                        Text("Non riusciti")
                        Spacer()
                        Button("Riprova tutti") { downloads.retryFailed() }.font(.footnote)
                    }
                }
            }
        }
        .navigationTitle("Download")
        .task {
            guard let database = model.database else { return }
            do {
                for try await value in database.observeDownloadQueue() { items = value }
            } catch {}
        }
    }
}

struct DownloadQueueRow: View {
    let track: TrackRecord
    let progress: Double?
    var error: String?

    var body: some View {
        HStack(spacing: 12) {
            Artwork(itemId: track.albumId, tag: nil, cornerRadius: 4, pixelSize: 120).frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.name).lineLimit(1)
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(1)
                } else if let progress {
                    ProgressView(value: progress)
                } else {
                    Text(track.artistNames ?? track.albumArtistName ?? "In attesa")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let progress, error == nil {
                Text("\(Int(progress * 100))%").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
