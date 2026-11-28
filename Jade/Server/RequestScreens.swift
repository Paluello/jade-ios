import SwiftUI
import JadeCore
import JadeServerKit

extension AlbumRequest {
    /// One line about where the request is, in Italian.
    var statusText: String {
        switch status {
        case .queued: return "In coda"
        case .searching: return "Cerco su Soulseek"
        case .downloading:
            if let detail = stepDetail, detail.hasPrefix("downloading:") {
                let counts = detail.dropFirst("downloading:".count).split(separator: "/")
                if counts.count == 2 { return "Download · \(counts[0]) di \(counts[1]) brani" }
            }
            return "Download in attesa"
        case .verifying: return "Controllo i file"
        case .importing: return "Lo metto in libreria"
        case .refreshing: return "Aggiorno Jellyfin"
        case .needsPick: return "Scegli tu la copia"
        case .awaitingApproval: return "Arrivato \(Self.relative(finishedDate))"
        case .approved: return "Approvato \(Self.relative(finishedDate))"
        case .rejected: return "Scartato \(Self.relative(finishedDate))" + (rejectReason.map { ": \($0)" } ?? "")
        case .failed: return Self.failureText(errorCode)
        case .cancelled: return "Annullato"
        case .unknown: return state
        }
    }

    static func failureText(_ code: String?) -> String {
        switch code {
        case "no_results": "Non trovato su Soulseek"
        case "download_failed": "Download non riuscito"
        case "verification_failed": "I file non corrispondono all'album"
        case "already_exists": "Una cartella con questo nome è già in libreria"
        case "import_failed": "Non sono riuscito a metterlo in libreria"
        default: "Non riuscito"
        }
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

/// Library › Requests: what is waiting for you, what is in progress, and the history.
struct RequestsView: View {
    @Environment(AppModel.self) private var model
    @State private var requests: [AlbumRequest] = []
    @State private var isLoading = true
    @State private var error: String?

    private var toCheck: [AlbumRequest] { requests.filter { $0.status == .awaitingApproval } }
    private var inProgress: [AlbumRequest] { requests.filter { $0.isWorking || $0.status == .needsPick } }
    private var history: [AlbumRequest] {
        requests.filter { [.approved, .rejected, .failed, .cancelled].contains($0.status) }
    }

    var body: some View {
        List {
            if !model.jadeServer.isConnected {
                ContentUnavailableView("Jade-Server non collegato", systemImage: "server.rack",
                                       description: Text("Collegalo da Account per cercare e richiedere album."))
            } else if isLoading && requests.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            } else if let error, requests.isEmpty {
                ContentUnavailableView("Richieste non disponibili", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if requests.isEmpty {
                ContentUnavailableView("Nessuna richiesta", systemImage: "magnifyingglass",
                                       description: Text("Cerca un album che non hai e tocca “Cerca online”."))
            } else {
                section("Da controllare", toCheck, highlighted: true)
                section("In corso", inProgress)
                section("Storico", history)
            }
        }
        .navigationTitle("Richieste")
        .refreshable { await load() }
        .task {
            // Refreshes while the page is open, faster while something is moving.
            while !Task.isCancelled {
                await load()
                let busy = requests.contains { $0.isWorking }
                try? await Task.sleep(for: .seconds(busy ? 4 : 20))
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [AlbumRequest], highlighted: Bool = false) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { request in
                    NavigationLink(value: RequestRoute(id: request.id)) { RequestRow(request: request) }
                }
            } header: {
                Text(highlighted ? "\(title) · \(items.count)" : title)
                    .foregroundStyle(highlighted ? Color.jade : Color.secondary)
            }
        }
    }

    private func load() async {
        guard model.jadeServer.isConnected else { isLoading = false; return }
        do {
            requests = try await model.jadeServer.perform { try await $0.requests() }
            error = nil
        } catch {
            self.error = error.jadeServerMessage
        }
        isLoading = false
        await model.jadeServer.refreshSummary()
    }
}

struct RequestRow: View {
    let request: AlbumRequest

    var body: some View {
        HStack(spacing: 12) {
            RemoteCover(url: request.coverURL, seed: request.releaseGroupId, cornerRadius: 6).frame(width: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(request.title).font(.body.weight(.semibold)).lineLimit(1)
                Text("\(request.artist) · \(request.statusText)").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                if request.status == .downloading, let progress = request.progress {
                    ProgressView(value: progress).tint(Color.jade)
                }
            }
            Spacer(minLength: 4)
            if request.status == .needsPick {
                Text("Scegli")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.jade)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Color.jade.opacity(0.15), in: Capsule())
            } else if request.status == .approved {
                Image(systemName: "checkmark").foregroundStyle(.green).accessibilityLabel("Approvato")
            } else if request.status == .rejected || request.status == .failed {
                Image(systemName: "xmark").foregroundStyle(.orange).accessibilityLabel("Non riuscito")
            }
        }
    }
}

/// One request: its checks, and the buttons that fit its state (approve, reject, pick a copy, retry, cancel).
struct RequestDetailView: View {
    @Environment(AppModel.self) private var model
    let route: RequestRoute
    @State private var request: AlbumRequest?
    @State private var error: String?
    @State private var isActing = false
    @State private var asksReject = false
    @State private var libraryAlbum: AlbumRecord?

    var body: some View {
        List {
            if let request {
                header(request)
                actions(request)
                if request.status == .needsPick, let candidates = request.candidates, !candidates.isEmpty {
                    candidatesSection(request, candidates)
                }
                if let tracks = request.tracks, !tracks.isEmpty {
                    Section("Brani") {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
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
                ContentUnavailableView("Richiesta non disponibile", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowSeparator(.hidden)
            }
        }
        .navigationTitle(request?.title ?? "Richiesta")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(request?.isWorking == true ? 3 : 30))
            }
        }
        .confirmationDialog("Cosa non va?", isPresented: $asksReject, titleVisibility: .visible) {
            Button("Prova un'altra copia") { act { try await $0.reject(id: route.id, reason: "copia sbagliata", tryAnother: true) } }
            Button("Lascia perdere", role: .destructive) { act { try await $0.reject(id: route.id, reason: nil, tryAnother: false) } }
        } message: {
            Text("L'album viene tolto dalla libreria. Resta 30 giorni in un cestino sul server, nel caso cambiassi idea.")
        }
    }

    @ViewBuilder
    private func header(_ request: AlbumRequest) -> some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                RemoteCover(url: request.coverURL, seed: request.releaseGroupId, cornerRadius: 10).frame(width: 110)
                VStack(alignment: .leading, spacing: 4) {
                    if request.status == .awaitingApproval {
                        Text("DA CONTROLLARE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.jade)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.jade.opacity(0.15), in: Capsule())
                    }
                    Text(request.title).font(.title3.bold())
                    Text(request.artist)
                    Text([request.year.map(String.init), request.source?.format.uppercased(), "\(request.trackCount) brani"]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                    if request.user.id != model.jadeServer.link?.user.id, let name = request.user.name {
                        Text("Chiesto da \(name)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .listRowBackground(Color.clear)

            LabeledContent("Stato", value: request.statusText)
            if request.status == .downloading, let progress = request.progress {
                ProgressView(value: progress).tint(Color.jade)
            }
            if let checks = request.checks {
                if checks.tracksMatch == true && checks.durationsOk == true {
                    checkRow("Brani e durate corrispondono all'edizione")
                }
                if checks.tagged == true { checkRow("Tag\(checks.cover == true ? " e copertina" : "") scritti") }
                if checks.jellyfinRefreshed == true {
                    checkRow("Già in Jellyfin")
                } else if checks.jellyfinRefreshed == false {
                    Label("Jellyfin non ha risposto: lo troverà alla prossima scansione", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            if let source = request.source {
                LabeledContent("Copia", value: "\(source.folder) · \(source.username)")
            }
            if request.status == .failed, let message = request.errorMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func checkRow(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.primary).symbolRenderingMode(.multicolor)
            .font(.subheadline)
    }

    @ViewBuilder
    private func actions(_ request: AlbumRequest) -> some View {
        Section {
            switch request.status {
            case .awaitingApproval:
                if let libraryAlbum {
                    NavigationLink(value: libraryAlbum) { Label("Apri e ascolta", systemImage: "play.circle") }
                } else {
                    Button("Cercalo nella libreria", systemImage: "arrow.clockwise") {
                        model.syncInBackground()
                        Task { await findInLibrary(request) }
                    }
                }
                Button {
                    act { try await $0.approve(id: request.id) }
                } label: {
                    Label("Va bene, tienilo", systemImage: "checkmark").font(.body.weight(.semibold))
                }
                .tint(Color.jade)
                Button("Non va bene…", systemImage: "xmark", role: .destructive) { asksReject = true }
            case .failed, .rejected, .cancelled:
                Button("Riprova", systemImage: "arrow.clockwise") { act { try await $0.retry(id: request.id) } }
            case .queued, .searching, .downloading, .needsPick, .refreshing, .verifying:
                Button("Annulla richiesta", systemImage: "xmark", role: .destructive) { act { try await $0.cancel(id: request.id) } }
            case .approved:
                if let libraryAlbum {
                    NavigationLink(value: libraryAlbum) { Label("Apri nella libreria", systemImage: "square.stack") }
                }
            case .importing, .unknown:
                EmptyView()
            }
            if isActing { HStack { Spacer(); ProgressView(); Spacer() } }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .disabled(isActing)
    }

    private func candidatesSection(_ request: AlbumRequest, _ candidates: [RequestCandidate]) -> some View {
        Section {
            ForEach(candidates) { candidate in
                Button {
                    act { try await $0.pick(id: request.id, candidateId: candidate.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(candidate.folder).lineLimit(1)
                            Spacer()
                            Text(candidate.format.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Text("\(candidate.trackCount) di \(request.trackCount) brani · \(ByteCountFormatter.string(fromByteCount: Int64(candidate.sizeBytes), countStyle: .file)) · \(candidate.username)")
                            .font(.footnote).foregroundStyle(candidate.trackCount == request.trackCount ? Color.secondary : Color.orange)
                    }
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Copie trovate")
        } footer: {
            Text("Nessuna copia era sicuramente giusta, quindi scegli tu. Meglio una con tutti i brani.")
        }
    }

    private func load() async {
        do {
            let value = try await model.jadeServer.perform { try await $0.request(id: route.id) }
            request = value
            if libraryAlbum == nil, [.awaitingApproval, .approved].contains(value.status) { await findInLibrary(value) }
        } catch {
            if request == nil { self.error = error.jadeServerMessage }
        }
    }

    /// The album in the local library, once Jellyfin has it and the app has synced.
    private func findInLibrary(_ request: AlbumRequest) async {
        guard let results = try? model.database?.search(request.title) else { return }
        let title = request.title.lowercased()
        libraryAlbum = results.albums.first { $0.name.lowercased() == title }
    }

    private func act(_ call: @escaping (JadeServerClient) async throws -> AlbumRequest) {
        Task {
            isActing = true
            defer { isActing = false }
            do {
                request = try await model.jadeServer.perform(call)
                error = nil
                await model.jadeServer.refreshSummary()
            } catch {
                self.error = error.jadeServerMessage
            }
        }
    }
}
