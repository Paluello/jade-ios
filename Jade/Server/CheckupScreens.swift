import SwiftUI
import JadeServerKit

/// Account › Jade-Server › Controllo libreria: albums in the library more than once, Jade imports that
/// lost songs, requests stuck for a day. Only administrators see it. Nothing moves without a confirmation,
/// and what moves goes to the server's trash, from where it can come back.
struct LibraryCheckupView: View {
    @Environment(AppModel.self) private var model
    @State private var report: LibraryCheckup?
    @State private var error: String?
    @State private var isLoading = false
    @State private var indexStarted = false

    private var server: JadeServerModel { model.jadeServer }

    var body: some View {
        List {
            if let report {
                summary(report)
                if !report.duplicates.isEmpty {
                    Section {
                        ForEach(report.duplicates) { group in
                            NavigationLink {
                                DuplicateAlbumView(group: group, trashDays: report.trashDays) { await load() }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title).lineLimit(1)
                                    Text("\(group.artist) · \(group.copies.count) copie")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Album doppi (\(report.duplicates.count))")
                    } footer: {
                        Text("Lo stesso album in più cartelle. Apri un album per scegliere quale copia tenere.")
                    }
                }
                if !report.damaged.isEmpty {
                    Section {
                        ForEach(report.damaged) { album in
                            NavigationLink(value: RequestRoute(id: album.requestId)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.title).lineLimit(1)
                                    Text(album.kind == "missing"
                                         ? String(localized: "\(album.artist) · la cartella non c'è più")
                                         : String(localized: "\(album.artist) · \(album.found) brani su \(album.expected)"))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Album rovinati")
                    } footer: {
                        Text("Album arrivati da Jade-Server a cui mancano brani, o spostati fuori dalla libreria.")
                    }
                }
                if !report.stuck.isEmpty {
                    Section {
                        ForEach(report.stuck) { request in
                            NavigationLink(value: RequestRoute(id: request.requestId)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(request.title).lineLimit(1)
                                    Text("\(request.artist) · ferma \(AlbumRequest.relative(Self.date(request.since)))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Richieste ferme")
                    } footer: {
                        Text("Non vanno avanti da più di un giorno. Puoi annullarle o riprovare.")
                    }
                }
                Section {
                    NavigationLink {
                        CheckupTrashView()
                    } label: {
                        Label("Cestino di Jade-Server", systemImage: "trash")
                    }
                } footer: {
                    Text("Le copie tolte restano qui \(report.trashDays) giorni e si possono rimettere a posto.")
                }
            } else if let error {
                ContentUnavailableView("Controllo non disponibile", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            }
        }
        .navigationTitle("Controllo libreria")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    @ViewBuilder
    private func summary(_ report: LibraryCheckup) -> some View {
        Section {
            if report.problemCount == 0 {
                Label("Nessun problema trovato", systemImage: "checkmark.seal.fill").foregroundStyle(Color.jade)
            } else {
                Label(report.problemCount == 1 ? String(localized: "1 cosa da sistemare") : String(localized: "\(report.problemCount) cose da sistemare"),
                      systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
            }
            if report.indexing || indexStarted {
                Label("Sto rileggendo la libreria…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
            } else {
                Button("Rileggi la libreria adesso", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await indexNow() }
                }
            }
        } footer: {
            if !report.pathsKnown {
                Text("Il server non conosce ancora le cartelle degli album: rileggi la libreria e torna qui tra qualche minuto.")
            } else if let date = report.indexedAt.flatMap(Self.date) {
                Text("Libreria letta \(AlbumRequest.relative(date)). Viene riletta da sola ogni 6 ore.")
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            report = try await server.libraryCheckup()
            error = nil
            if report?.indexing == false { indexStarted = false }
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

    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

/// One album found more than once: every copy with songs, format and size, and which ones to take away.
struct DuplicateAlbumView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let group: DuplicateAlbum
    let trashDays: Int
    let onChange: () async -> Void

    /// Folders to move to the trash. Starts with every copy except the recommended one.
    @State private var chosen: Set<String> = []
    @State private var confirms = false
    @State private var isMoving = false
    @State private var error: String?

    private var keptCount: Int { group.copies.filter { $0.id.map { !chosen.contains($0) } ?? true }.count }

    var body: some View {
        List {
            Section {
                ForEach(group.copies, id: \.self) { copy in
                    row(copy)
                }
            } header: {
                Text("\(group.artist) · \(group.title)")
            } footer: {
                Text(group.reason == "musicbrainz"
                     ? String(localized: "Hanno lo stesso ID MusicBrainz: sono di sicuro lo stesso album.")
                     : String(localized: "Hanno lo stesso nome. Controlla che non siano due album diversi con lo stesso titolo."))
            }

            if !group.copies.contains(where: \.canMove) {
                Section {
                    Text("Nessuna di queste copie è nella cartella della musica che Jade-Server vede, quindi da qui non si può spostare niente. Rileggi la libreria e riprova; se resta così, sistemala a mano sul server.")
                        .foregroundStyle(.secondary)
                }
            } else {
            Section {
                Button(role: .destructive) {
                    confirms = true
                } label: {
                    HStack {
                        Label(chosen.count == 1 ? String(localized: "Togli 1 copia") : String(localized: "Togli \(chosen.count) copie"), systemImage: "trash")
                        Spacer()
                        if isMoving { ProgressView() }
                    }
                }
                .disabled(chosen.isEmpty || keptCount == 0 || isMoving)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            } footer: {
                Text("Le copie tolte vanno nel cestino di Jade-Server per \(trashDays) giorni: non viene cancellato niente, e puoi rimetterle a posto dal cestino. Una copia resta sempre.")
            }
            }
        }
        .navigationTitle("Album doppio")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if chosen.isEmpty {
                chosen = Set(group.copies.filter { !$0.recommended && $0.canMove }.compactMap(\.id))
            }
        }
        .confirmationDialog(
            chosen.count == 1 ? String(localized: "Spostare 1 copia nel cestino?") : String(localized: "Spostare \(chosen.count) copie nel cestino?"),
            isPresented: $confirms, titleVisibility: .visible
        ) {
            Button("Sposta nel cestino", role: .destructive) { Task { await move() } }
        } message: {
            Text(chosen.sorted().joined(separator: "\n"))
        }
    }

    @ViewBuilder
    private func row(_ copy: DuplicateCopy) -> some View {
        let removing = copy.id.map(chosen.contains) ?? false
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(copy.name).font(.body.weight(.semibold)).lineLimit(2)
                Spacer()
                if copy.recommended {
                    Text("Consigliata").font(.caption.weight(.semibold)).foregroundStyle(Color.jade)
                }
            }
            Text(details(copy)).font(.footnote).foregroundStyle(.secondary)
            if let folder = copy.id {
                Text(folder).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
            }
            if let jade = copy.addedByJade {
                Text("Arrivata da Jade-Server \(AlbumRequest.relative(jade.at.flatMap(LibraryCheckupView.date)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let folder = copy.id, copy.canMove {
                Picker("", selection: Binding(
                    get: { removing },
                    set: { remove in
                        if remove { chosen.insert(folder) } else { chosen.remove(folder) }
                    }
                )) {
                    Text("Tieni").tag(false)
                    Text("Togli").tag(true)
                }
                .pickerStyle(.segmented)
            } else {
                Text("Non la trovo sul disco del server: non si può spostare da qui.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .opacity(removing ? 0.6 : 1)
    }

    private func details(_ copy: DuplicateCopy) -> String {
        var parts = [String(localized: "\(copy.tracks) brani")]
        if !copy.formats.isEmpty { parts.append(copy.formats.map { $0.uppercased() }.joined(separator: ", ")) }
        if copy.sizeBytes > 0 { parts.append(ByteCountFormatter.string(fromByteCount: copy.sizeBytes, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    private func move() async {
        isMoving = true
        defer { isMoving = false }
        do {
            _ = try await model.jadeServer.moveToTrash(folders: Array(chosen))
            model.syncInBackground()
            await onChange()
            dismiss()
        } catch {
            self.error = error.jadeServerMessage
        }
    }
}

/// Copies taken away in the checkup, still on the server: each can go back to its folder.
struct CheckupTrashView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [TrashItem]?
    @State private var error: String?
    @State private var restoring: String?

    var body: some View {
        List {
            if let items {
                if items.isEmpty {
                    Text("Il cestino è vuoto.").foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.folder).lineLimit(2)
                            Text(item.daysLeft == 1 ? String(localized: "Cancellata tra 1 giorno") : String(localized: "Cancellata tra \(item.daysLeft) giorni"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if restoring == item.id {
                            ProgressView()
                        } else {
                            Button("Rimetti") { Task { await restore(item) } }
                                .buttonStyle(.bordered)
                                .tint(Color.jade)
                        }
                    }
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle("Cestino")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            items = try await model.jadeServer.trash()
            error = nil
        } catch {
            self.error = error.jadeServerMessage
        }
    }

    private func restore(_ item: TrashItem) async {
        restoring = item.id
        defer { restoring = nil }
        do {
            try await model.jadeServer.restore(item)
            model.syncInBackground()
            await load()
        } catch {
            self.error = error.jadeServerMessage
        }
    }
}
