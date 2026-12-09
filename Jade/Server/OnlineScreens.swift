import SwiftUI
import JadeServerKit

struct OnlineSearchRoute: Hashable { let query: String }
struct CatalogAlbumRoute: Hashable { let id: String; let title: String }
struct CatalogArtistRoute: Hashable { let id: String; let name: String }
struct RequestRoute: Hashable { let id: Int }

/// A cover from the Cover Art Archive (albums not in the library yet).
struct RemoteCover: View {
    let url: URL?
    let seed: String
    var cornerRadius: CGFloat = 8

    var body: some View {
        Artwork.color(for: seed)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if AppModel.isDemo {
                        DemoArt(id: seed)
                    } else {
                        Image(systemName: "music.note").font(.title3).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The big yellow "Cerca online" card: in Search, above the library results and when there are none.
struct OnlineSearchButton: View {
    let query: String

    var body: some View {
        NavigationLink(value: OnlineSearchRoute(query: query)) {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(Color.jade, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cerca online").font(.headline).foregroundStyle(.primary)
                    Text("Artisti, album e brani da richiedere")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color.jade.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.jade.opacity(0.35)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "Richiedi", "Richiesto" or "In libreria" next to an album from the catalog.
struct RequestBadge: View {
    let inLibrary: Bool
    let isRequested: Bool
    let isSending: Bool
    let request: () -> Void

    var body: some View {
        if inLibrary {
            tag(String(localized: "In libreria"), foreground: .secondary, background: Color(.tertiarySystemFill))
        } else if isRequested {
            tag(String(localized: "Richiesto"), foreground: Color.jade, background: Color.jade.opacity(0.15))
        } else if isSending {
            ProgressView()
        } else {
            Button("Richiedi", action: request)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Color.jade)
                .foregroundStyle(.black)
                .controlSize(.small)
        }
    }

    private func tag(_ text: String, foreground: some ShapeStyle, background: Color) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(background, in: Capsule())
    }
}

/// Results from MusicBrainz for a search that found nothing (or not enough) in the library.
struct OnlineSearchView: View {
    @Environment(AppModel.self) private var model
    let query: String
    @State private var albums: [CatalogAlbum] = []
    @State private var artists: [CatalogArtist] = []
    @State private var songs: [CatalogSong] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var sending: Set<String> = []
    @State private var requested: Set<String> = []
    /// Albums the server said are already in the library when asked for.
    @State private var owned: Set<String> = []
    /// Jade-Server can connect by itself, so the note may not have been seen in Account yet.
    @AppStorage("jade.server.responsibleUseSeen") private var responsibleUseSeen = false

    var body: some View {
        List {
            if isLoading {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            } else if let error {
                ContentUnavailableView("Ricerca non riuscita", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if albums.isEmpty && artists.isEmpty && songs.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                if !artists.isEmpty {
                    Section("Artisti") {
                        ForEach(artists) { artist in
                            NavigationLink(value: CatalogArtistRoute(id: artist.id, name: artist.name)) {
                                HStack(spacing: 12) {
                                    RemoteCover(url: artist.imageURL, seed: artist.id, cornerRadius: 22).frame(width: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(artist.name)
                                        if let detail = [artist.disambiguation, artist.country].compactMap({ $0 }).first {
                                            Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if !songs.isEmpty {
                    Section("Brani") {
                        ForEach(songs.prefix(6)) { song in
                            NavigationLink(value: CatalogAlbumRoute(id: song.album.id, title: song.album.title)) {
                                HStack(spacing: 12) {
                                    RemoteCover(url: song.album.coverURL, seed: song.album.id, cornerRadius: 6).frame(width: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(song.title).lineLimit(1)
                                        Text("\(song.artist) · \(song.album.title)")
                                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    if song.album.inLibrary == true {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.jade).accessibilityLabel("Album in libreria")
                                    } else if song.album.isRequested {
                                        Image(systemName: "clock").foregroundStyle(Color.jade).accessibilityLabel("Album richiesto")
                                    }
                                }
                            }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("Album") {
                        ForEach(albums) { album in
                            NavigationLink(value: CatalogAlbumRoute(id: album.id, title: album.title)) {
                                HStack(spacing: 12) {
                                    RemoteCover(url: album.coverURL, seed: album.id, cornerRadius: 6).frame(width: 56)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.title).font(.body.weight(.semibold)).lineLimit(1)
                                        Text([album.artist, album.year.map(String.init), album.kind].compactMap { $0 }
                                            .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    RequestBadge(inLibrary: album.inLibrary == true || owned.contains(album.id),
                                                 isRequested: album.isRequested || requested.contains(album.id),
                                                 isSending: sending.contains(album.id)) {
                                        Task { await request(album) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Online")
        .alert("Prima di richiedere", isPresented: Binding(
            get: { !responsibleUseSeen && !AppModel.isDemo },
            set: { if !$0 { responsibleUseSeen = true } }
        )) {
            Button("Ho capito") { responsibleUseSeen = true }
        } message: {
            Text(JadeServerSection.responsibleUse)
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            artists = Array(((try? await model.jadeServer.perform { try await $0.searchArtists(query) }) ?? []).prefix(4))
            albums = try await model.jadeServer.perform { try await $0.searchAlbums(query) }
            isLoading = false
            songs = (try? await model.jadeServer.perform { try await $0.searchSongs(query) }) ?? []
            error = nil
        } catch {
            self.error = error.jadeServerMessage
        }
    }

    private func request(_ album: CatalogAlbum) async {
        sending.insert(album.id)
        defer { sending.remove(album.id) }
        do {
            _ = try await model.jadeServer.perform { try await $0.requestAlbum(releaseGroupId: album.id, releaseId: nil) }
            requested.insert(album.id)
            await model.jadeServer.refreshSummary()
        } catch JadeServerError.alreadyInLibrary {
            // The server found it under another name: no download. "Richiedi comunque" is in the album page.
            owned.insert(album.id)
        } catch {
            // As before: the badge goes back to "Richiedi" and the person can try again.
        }
    }
}

/// An album from the catalog: editions, track list, and the button to request it.
struct OnlineAlbumView: View {
    @Environment(AppModel.self) private var model
    let route: CatalogAlbumRoute
    @State private var album: CatalogAlbumDetail?
    @State private var editionId: String?
    @State private var error: String?
    @State private var isSending = false
    @State private var sentRequestId: Int?
    @State private var owned: OwnedAlbum?
    @State private var confirmsForce = false

    private var edition: Edition? {
        album?.editions.first { $0.id == editionId } ?? album?.defaultEdition
    }

    var body: some View {
        List {
            if let album {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        RemoteCover(url: album.coverURL, seed: album.id, cornerRadius: 10).frame(width: 120)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(album.title).font(.title3.bold())
                            Text(album.artist)
                            if let year = album.year { Text(String(year)).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    if let id = sentRequestId ?? album.requestId {
                        NavigationLink(value: RequestRoute(id: id)) {
                            Label("Richiesto: vedi lo stato", systemImage: "clock")
                        }
                    } else if album.inLibrary == true || owned != nil {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("È già nella tua libreria", systemImage: "checkmark.circle.fill")
                            if let owned, owned.name != album.title || owned.artist != album.artist {
                                Text("Come «\(owned.name)» di \(owned.artist)").font(.footnote)
                            }
                        }
                        .foregroundStyle(.secondary)
                        Button("Richiedi comunque…", systemImage: "plus.circle") { confirmsForce = true }
                            .disabled(isSending || edition == nil)
                    } else {
                        Button {
                            Task { await request(album) }
                        } label: {
                            HStack {
                                Label("Richiedi questo album", systemImage: "plus.circle.fill")
                                Spacer()
                                if isSending { ProgressView() }
                            }
                        }
                        .disabled(isSending || edition == nil)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }

                if album.editions.count > 1 {
                    Section {
                        Picker("Edizione", selection: Binding(get: { edition?.id ?? "" }, set: { editionId = $0 })) {
                            ForEach(album.editions) { edition in
                                Text(edition.summary).tag(edition.id)
                            }
                        }
                    } footer: {
                        Text("Di solito va bene quella proposta: è l'edizione più diffusa.")
                    }
                }

                if let edition {
                    Section("Brani") {
                        ForEach(Array(edition.tracks.enumerated()), id: \.offset) { _, track in
                            HStack {
                                Text("\(track.position)").foregroundStyle(.secondary).monospacedDigit().frame(width: 24, alignment: .trailing)
                                Text(track.title).lineLimit(1)
                                Spacer()
                                Text(Format.duration(track.durationSeconds)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            } else if let error {
                ContentUnavailableView("Album non disponibile", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            }
        }
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Ce l'hai già. Richiederlo comunque?", isPresented: $confirmsForce, titleVisibility: .visible) {
            Button("Richiedi comunque") { if let album { Task { await request(album, force: true) } } }
        } message: {
            Text("Avrai due copie dello stesso album. Ha senso solo se vuoi un'altra edizione; i doppioni li trovi poi in Account › Jade-Server › Controllo libreria.")
        }
        .task { await load() }
    }

    private func load() async {
        do {
            album = try await model.jadeServer.perform { try await $0.album(id: route.id) }
        } catch {
            self.error = error.jadeServerMessage
        }
    }

    private func request(_ album: CatalogAlbumDetail, force: Bool = false) async {
        isSending = true
        defer { isSending = false }
        do {
            let chosen = edition?.id
            let response = try await model.jadeServer.perform {
                try await $0.requestAlbum(releaseGroupId: album.id, releaseId: chosen, force: force)
            }
            sentRequestId = response.request.id
            error = nil
            await model.jadeServer.refreshSummary()
        } catch JadeServerError.alreadyInLibrary(let found) {
            owned = found
            error = nil
        } catch {
            self.error = error.jadeServerMessage
        }
    }
}

/// An artist from the catalog: their albums, studio albums first, and a button to request them all.
struct OnlineArtistView: View {
    @Environment(AppModel.self) private var model
    let route: CatalogArtistRoute
    @State private var albums: [CatalogAlbum] = []
    @State private var photo: URL?
    @State private var isLoading = true
    @State private var error: String?
    @State private var confirmsAll = false
    @State private var progress: (done: Int, total: Int)?
    @State private var requested: Set<String> = []
    /// Albums the server found in the library when asked for (under another name, say).
    @State private var owned: Set<String> = []
    @State private var notice: String?

    /// Studio albums (no Live, Compilation...) not in the library and not requested yet.
    private var missingStudioAlbums: [CatalogAlbum] {
        albums.filter {
            $0.type == "Album" && ($0.secondaryTypes ?? []).isEmpty
                && $0.inLibrary != true && !owned.contains($0.id) && !$0.isRequested && !requested.contains($0.id)
        }
    }

    var body: some View {
        List {
            if isLoading {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            } else if let error, albums.isEmpty {
                ContentUnavailableView("Artista non disponibile", systemImage: "exclamationmark.triangle", description: Text(error))
            }
            if !isLoading, !albums.isEmpty {
                VStack(spacing: 10) {
                    RemoteCover(url: photo, seed: route.id, cornerRadius: 70).frame(width: 140)
                    Text(route.name).font(.title2.bold()).multilineTextAlignment(.center)
                    let ownedCount = albums.filter { $0.inLibrary == true || owned.contains($0.id) }.count
                    if ownedCount > 0 {
                        Text("Ne hai già \(ownedCount) in libreria").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
                .padding(.vertical, 8)
                Section {
                    if let progress {
                        HStack {
                            Text("Richiedo \(progress.done) di \(progress.total)…")
                            Spacer()
                            ProgressView()
                        }
                    } else if missingStudioAlbums.isEmpty {
                        Label("Hai già (o hai chiesto) tutti gli album in studio", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            confirmsAll = true
                        } label: {
                            Label("Richiedi tutta la discografia", systemImage: "square.stack.3d.down.forward.fill")
                                .font(.body.weight(.semibold))
                        }
                        .tint(Color.jade)
                    }
                    if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } footer: {
                    if progress == nil, !missingStudioAlbums.isEmpty {
                        Text("\(missingStudioAlbums.count) album in studio che non hai. Live e raccolte li puoi chiedere uno per uno.")
                    }
                }
            }
            Section {
                ForEach(albums) { album in
                    NavigationLink(value: CatalogAlbumRoute(id: album.id, title: album.title)) {
                        HStack(spacing: 12) {
                            RemoteCover(url: album.coverURL, seed: album.id, cornerRadius: 6).frame(width: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(album.title).lineLimit(1)
                                Text([album.year.map(String.init), album.kind].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if album.inLibrary == true || owned.contains(album.id) {
                                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.jade).accessibilityLabel("In libreria")
                            } else if album.isRequested || requested.contains(album.id) {
                                Image(systemName: "clock").foregroundStyle(Color.jade).accessibilityLabel("Richiesto")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Richiedere \(missingStudioAlbums.count) album di \(route.name)?",
                            isPresented: $confirmsAll, titleVisibility: .visible) {
            Button("Richiedi tutti") { Task { await requestAll() } }
        } message: {
            Text("Jade-Server li scarica due alla volta. Ognuno arriva in Richieste da controllare.")
        }
        .task {
            defer { isLoading = false }
            do {
                let detail = try await model.jadeServer.perform { try await $0.artist(id: route.id) }
                albums = detail.albums
                photo = detail.imageURL
            } catch {
                self.error = error.jadeServerMessage
            }
        }
    }

    private func requestAll() async {
        let list = missingStudioAlbums
        error = nil
        notice = nil
        progress = (0, list.count)
        var failed = 0
        var skipped = 0
        for (index, album) in list.enumerated() {
            do {
                _ = try await model.jadeServer.perform { try await $0.requestAlbum(releaseGroupId: album.id, releaseId: nil) }
                requested.insert(album.id)
            } catch JadeServerError.alreadyInLibrary {
                skipped += 1
                owned.insert(album.id)
            } catch {
                failed += 1
            }
            progress = (index + 1, list.count)
        }
        progress = nil
        if skipped > 0 { notice = String(localized: "\(skipped) li avevi già e li ho saltati.") }
        if failed > 0 { error = String(localized: "\(failed) album non sono stati richiesti. Riprova tra poco.") }
        await model.jadeServer.refreshSummary()
    }
}
