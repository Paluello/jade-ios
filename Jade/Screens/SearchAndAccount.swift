import SwiftUI
import JadeCore

/// One field, results grouped by Artists, Albums, Songs. Searches the local library, so it works offline.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var text = Self.demoQuery
    @State private var results = SearchResults()

    /// `-JadeDemoSearch <text>` opens search with that text typed (screenshots).
    private static var demoQuery: String {
        let args = ProcessInfo.processInfo.arguments
        guard AppModel.isDemo, let i = args.firstIndex(of: "-JadeDemoSearch"), i + 1 < args.count else { return "" }
        return args[i + 1]
    }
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
                        OnlineSearchButton(query: text)
                            .simultaneousGesture(TapGesture().onEnded { remember(text) })
                    }
                }
                .listRowSeparator(.hidden)
            } else {
                if model.jadeServer.isConnected {
                    OnlineSearchButton(query: text)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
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
                    model.syncInBackground(full: true, userInitiated: true)
                } label: {
                    Label("Aggiorna libreria", systemImage: "arrow.clockwise")
                }
                .disabled(model.isSyncing)
                if model.isSyncing {
                    SyncProgressRow()
                }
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

            JamSection()

            AppIconSection()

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

/// Two icons: the yellow one (default) and the black one with the yellow dot, like the website title.
private struct AppIconSection: View {
    private struct Choice: Identifiable {
        let id: String?   // nil = the main icon
        let name: String
        let preview: String
    }

    private let choices = [
        Choice(id: nil, name: "Giallo", preview: "IconaGiallo"),
        Choice(id: "AppIconPunto", name: "Nero col punto", preview: "IconaPunto"),
    ]

    @State private var current = UIApplication.shared.alternateIconName

    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            Section("Icona") {
                HStack(spacing: 20) {
                    ForEach(choices) { choice in
                        Button {
                            guard current != choice.id else { return }
                            Task { @MainActor in
                                do {
                                    try await UIApplication.shared.setAlternateIconName(choice.id)
                                    current = choice.id
                                } catch {
                                    current = UIApplication.shared.alternateIconName
                                }
                            }
                        } label: {
                            VStack(spacing: 8) {
                                Image(choice.preview)
                                    .resizable()
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                                            .strokeBorder(current == choice.id ? Color.jade : Color.secondary.opacity(0.3),
                                                          lineWidth: current == choice.id ? 3 : 1)
                                    }
                                Text(choice.name)
                                    .font(.footnote)
                                    .foregroundStyle(current == choice.id ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Icona \(choice.name)")
                        .accessibilityAddTraits(current == choice.id ? .isSelected : [])
                    }
                    Spacer()
                }
                .padding(.vertical, 6)
            }
        }
    }
}

/// What the library sync is doing right now: the step, how far it is, and a bar.
struct SyncProgressRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.syncHeadline).font(.subheadline.weight(.semibold))
            Text(model.syncDetail).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            if let fraction = model.syncFraction {
                ProgressView(value: fraction)
            } else {
                ProgressView().frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Puoi uscire dall'app: continua in sottofondo e, se si ferma, riprende da dove era arrivata.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
