import SwiftUI
import JadeCore
import JadeServerKit

/// Shown in Home while Jade-Server doesn't know enough of your plays yet.
struct LearningCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles").font(.title3).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Per te").font(.headline)
                Text("Jade sta imparando i tuoi gusti. Ascolta un po' di musica e qui compariranno i suggerimenti.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal)
    }
}

/// Account › Jade-Server › Suggerimenti: what the server has received and knows, and what you hid.
struct SuggestionSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var summary: PlaysSummary?
    @State private var health: LibraryHealth?
    @State private var hidden: [HiddenSuggestion] = []
    @State private var error: String?
    @State private var indexStarted = false

    private var server: JadeServerModel { model.jadeServer }

    var body: some View {
        List {
            Section {
                if let summary {
                    LabeledContent("Ascolti ricevuti", value: "\(summary.counted)")
                    LabeledContent("Nelle ultime 24 ore", value: "\(summary.countedLast24h)")
                    LabeledContent("Saltati", value: "\(summary.skipped)")
                } else {
                    ProgressView()
                }
            } header: {
                Text("I tuoi ascolti")
            } footer: {
                Text("Contano gli ascolti di almeno 30 secondi e di metà brano (o 4 minuti). Restano sul tuo Jade-Server e non vengono mandati a nessuno.")
            }

            Section {
                if let health {
                    LabeledContent("Brani collegati a MusicBrainz", value: health.linkedShare.formatted(.percent.precision(.fractionLength(0))))
                    LabeledContent("Brani nella libreria", value: "\(health.tracks)")
                    LabeledContent("Artisti conosciuti", value: String(localized: "\(health.artists.profiled) su \(health.artists.total)"))
                    if health.indexing || indexStarted {
                        Label("Sto rileggendo la libreria…", systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.secondary)
                    } else if let link = server.link, link.user.isAdmin {
                        Button("Rileggi la libreria adesso", systemImage: "arrow.triangle.2.circlepath") {
                            Task { await indexNow() }
                        }
                    }
                } else {
                    ProgressView()
                }
            } header: {
                Text("Salute della libreria")
            } footer: {
                Text("I suggerimenti collegano gli artisti grazie agli ID MusicBrainz nei tag dei brani. Gli album arrivati da Jade-Server li hanno già; per gli altri puoi usare MusicBrainz Picard. La libreria viene riletta ogni 6 ore.")
            }

            if let albums = health?.unlinkedAlbums, !albums.isEmpty {
                Section("Album senza ID MusicBrainz") {
                    ForEach(albums, id: \.self) { album in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(album.album.isEmpty ? String(localized: "Senza album") : album.album)
                            Text("\(album.albumArtist) · \(album.tracks) brani").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                if hidden.isEmpty {
                    Text("Niente. Nei suggerimenti tieni premuto un brano e scegli \"Non mi interessa\".")
                        .foregroundStyle(.secondary)
                }
                ForEach(hidden) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.label.isEmpty ? item.key : item.label)
                        Text(Self.kindName(item.kind)).font(.footnote).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Mostra di nuovo", role: .destructive) { Task { await unhide(item) } }
                    }
                }
            } header: {
                Text("Non mi interessano")
            } footer: {
                if !hidden.isEmpty { Text("Scorri verso sinistra per farli tornare nei suggerimenti.") }
            }
        }
        .navigationTitle("Suggerimenti")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .alert("Jade-Server", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Ok", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private static func kindName(_ kind: String) -> String {
        switch kind {
        case "artist": String(localized: "Artista")
        case "album": String(localized: "Album")
        default: String(localized: "Brano")
        }
    }

    private func load() async {
        do {
            summary = try await server.playsSummary()
            health = try await server.libraryHealth()
            hidden = try await server.hidden()
        } catch {
            self.error = error.jadeServerMessage
        }
    }

    private func indexNow() async {
        do {
            try await server.indexLibrary()
            indexStarted = true
        } catch {
            self.error = error.jadeServerMessage
        }
    }

    private func unhide(_ item: HiddenSuggestion) async {
        do {
            try await server.unhide(item)
            hidden.removeAll { $0 == item }
        } catch {
            self.error = error.jadeServerMessage
        }
    }
}
