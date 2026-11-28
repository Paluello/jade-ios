import SwiftUI
import JadeCore

/// One field, results grouped by Artists, Albums, Songs. Searches the local library, so it works offline.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var results = SearchResults()
    @AppStorage("jade.recentSearches") private var recentStorage = ""

    private var recent: [String] { recentStorage.split(separator: "\n").map(String.init) }

    var body: some View {
        List {
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                if !recent.isEmpty {
                    Section {
                        ForEach(recent, id: \.self) { term in
                            Button {
                                text = term
                            } label: {
                                Label(term, systemImage: "clock.arrow.circlepath")
                            }
                            .foregroundStyle(.primary)
                        }
                    } header: {
                        HStack {
                            Text("Ricerche recenti")
                            Spacer()
                            Button("Cancella") { recentStorage = "" }.font(.footnote)
                        }
                    }
                }
            } else if results.isEmpty {
                ContentUnavailableView {
                    Label("Nessun risultato per “\(text)”", systemImage: "magnifyingglass")
                } description: {
                    Text(model.jadeServer.isConnected
                         ? "Non è nella tua libreria. Puoi cercarlo online e chiederlo a Jade-Server."
                         : "Controlla come l'hai scritto, o prova con meno parole.")
                } actions: {
                    if model.jadeServer.isConnected {
                        NavigationLink(value: OnlineSearchRoute(query: text)) {
                            Label("Cerca online", systemImage: "globe")
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(Color.jade)
                        .foregroundStyle(.black)
                        .simultaneousGesture(TapGesture().onEnded { remember(text) })
                    }
                }
                .listRowSeparator(.hidden)
            } else {
                if !results.artists.isEmpty {
                    Section("Artisti") {
                        ForEach(results.artists) { artist in
                            NavigationLink(value: artist) {
                                HStack(spacing: 12) {
                                    Artwork(itemId: artist.id, tag: artist.imageTag, cornerRadius: 22, pixelSize: 120).frame(width: 44)
                                    Text(artist.name)
                                }
                            }
                        }
                    }
                }
                if !results.albums.isEmpty {
                    Section("Album") {
                        ForEach(results.albums) { album in
                            NavigationLink(value: album) {
                                HStack(spacing: 12) {
                                    Artwork(itemId: album.id, tag: album.imageTag, cornerRadius: 6, pixelSize: 120).frame(width: 52)
                                    VStack(alignment: .leading) {
                                        Text(album.name).lineLimit(1)
                                        Text(album.albumArtistName ?? "").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !results.playlists.isEmpty {
                    Section("Playlist") {
                        ForEach(results.playlists) { playlist in
                            NavigationLink(value: playlist) { PlaylistRow(playlist: playlist) }
                        }
                    }
                }
                if !results.tracks.isEmpty || !results.lyricMatches.isEmpty {
                    Section("Brani") {
                        ForEach(results.tracks) { track in
                            TrackRow(track: track, queue: [track], showsCover: true)
                        }
                        // Found inside the lyrics: the matching line instead of the artist, and a "Nel testo" tag.
                        ForEach(results.lyricMatches) { match in
                            TrackRow(track: match.track, queue: [match.track], showsCover: true,
                                     subtitle: "“\(match.line)”", tag: "Nel testo")
                        }
                    }
                }
            }
            if model.jadeServer.isConnected, !results.isEmpty, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    NavigationLink(value: OnlineSearchRoute(query: text)) {
                        Label("Non c'è quello che cerchi? Cerca online", systemImage: "globe")
                            .foregroundStyle(Color.jade)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Ricerca")
        .searchable(text: $text, prompt: "Artisti, album, brani, testi")
        .onSubmit(of: .search) { remember(text) }
        .task(id: text) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            results = (try? model.database?.search(text)) ?? SearchResults()
        }
    }

    private func remember(_ term: String) {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let list = [clean] + recent.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        recentStorage = list.prefix(8).joined(separator: "\n")
    }
}

/// Every setting lives here, not scattered across the other tabs.
struct AccountView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsDeleteDownloads = false
    @State private var confirmsSignOut = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        Form {
            if let session = model.session {
                Section {
                    HStack(spacing: 14) {
                        AsyncImage(url: model.avatarURL) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Text(String(session.userName.prefix(1)).uppercased())
                                    .font(.title2.bold())
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(Color.jade)
                            }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.userName).font(.headline)
                            Text(session.baseURL.host() ?? session.baseURL.absoluteString)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        // Status colours, not the app's yellow.
                        Label(model.isOffline ? "Offline" : "Online", systemImage: "circle.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.caption)
                            .foregroundStyle(model.isOffline ? Color.orange : Color.green)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                Button {
                    model.syncInBackground()
                } label: {
                    HStack {
                        Label("Aggiorna libreria", systemImage: "arrow.clockwise")
                        Spacer()
                        if model.isSyncing { ProgressView() }
                    }
                }
                .disabled(model.isSyncing)
                if model.lyricsCount > 0 {
                    LabeledContent("Testi sul dispositivo", value: "\(model.lyricsCount)")
                }
            } header: {
                Text("Libreria")
            } footer: {
                Text("La ricerca guarda anche dentro i testi delle canzoni, anche senza connessione.")
            }

            Section {
                LabeledContent("Spazio usato", value: ByteCountFormatter.string(fromByteCount: model.downloads.downloadedBytes, countStyle: .file))
                if model.downloads.activeCount > 0 {
                    LabeledContent("In download", value: "\(model.downloads.activeCount)")
                }
                if model.downloads.failedCount > 0 {
                    Button("Riprova i \(model.downloads.failedCount) non riusciti", systemImage: "arrow.clockwise") { model.downloads.retryFailed() }
                }
                Button("Elimina tutti i download", systemImage: "trash", role: .destructive) { confirmsDeleteDownloads = true }
                    .disabled(model.downloads.states.isEmpty)
            } header: {
                Text("Download")
            } footer: {
                Text("I brani scaricati si ascoltano anche senza connessione. Si scarica il file originale, nella qualità del server.")
            }
            .confirmationDialog("Eliminare tutti i brani scaricati?", isPresented: $confirmsDeleteDownloads, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) { Task { await model.downloads.removeAll() } }
            }

            JadeServerSection()

            Section("Jade") {
                LabeledContent("Versione", value: version)
            }

            Section {
                Button("Esci", role: .destructive) { confirmsSignOut = true }
                    .confirmationDialog("Uscire da Jade?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                        Button(model.downloads.doneCount > 0 ? "Esci ed elimina i download" : "Esci", role: .destructive) {
                            Task { await model.signOut() }
                        }
                    } message: {
                        if model.downloads.doneCount > 0 {
                            Text("I \(model.downloads.doneCount) brani scaricati (\(ByteCountFormatter.string(fromByteCount: model.downloads.downloadedBytes, countStyle: .file))) verranno eliminati da questo iPhone. Potrai riscaricarli dopo aver fatto di nuovo l'accesso.")
                        } else {
                            Text("La libreria locale viene cancellata; torna al prossimo accesso.")
                        }
                    }
            }
        }
        .navigationTitle("Account")
    }
}
