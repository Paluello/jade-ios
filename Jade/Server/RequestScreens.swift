import SwiftUI
import JadeCore
import JadeServerKit

extension AlbumRequest {
    /// One line about where the request is, in Italian.
    var statusText: String {
        switch status {
        case .queued: return String(localized: "request.queued", defaultValue: "In coda")
        case .searching: return String(localized: "Cerco una copia")
        case .downloading:
            if let detail = stepDetail, detail.hasPrefix("downloading:") {
                let counts = detail.dropFirst("downloading:".count).split(separator: "/")
                if counts.count == 2 { return String(localized: "Download · \(String(counts[0])) di \(String(counts[1])) brani") }
            }
            return String(localized: "Download in attesa")
        case .verifying: return String(localized: "Controllo i file")
        case .importing: return String(localized: "Lo metto in libreria")
        case .refreshing: return String(localized: "Aggiorno Jellyfin")
        case .needsPick: return String(localized: "Scegli tu la copia")
        case .awaitingApproval: return String(localized: "Arrivato \(Self.relative(finishedDate))")
        case .approved: return String(localized: "Approvato \(Self.relative(finishedDate))")
        case .rejected: return String(localized: "Scartato \(Self.relative(finishedDate))") + (rejectReason.map { ": \($0)" } ?? "")
        case .failed: return Self.failureText(errorCode)
        case .cancelled: return String(localized: "Annullato")
        case .unknown: return state
        }
    }

    static func failureText(_ code: String?) -> String {
        switch code {
        case "no_results": String(localized: "Nessuna copia trovata")
        case "download_failed": String(localized: "Download non riuscito")
        case "verification_failed": String(localized: "I file non corrispondono all'album")
        case "already_exists": String(localized: "Una cartella con questo nome è già in libreria")
        case "already_in_library": String(localized: "Ce l'hai già in libreria: non ho scaricato niente")
        case "import_failed": String(localized: "Non sono riuscito a metterlo in libreria")
        default: String(localized: "Non riuscito")
        }
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "it")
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
                section(String(localized: "Da controllare"), toCheck, highlighted: true)
                section(String(localized: "In corso"), inProgress)
                section(String(localized: "Storico"), history)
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
                Text(highlighted ? "\(title) · \(items.count)" : title) // title arrives already localized
                    .foregroundStyle(highlighted ? Color.jade : Color.secondary)
            }
        }
    }

    private func load() async {
        guard model.jadeServer.isConnected else { isLoading = false; return }
        do {
            let previous = Set(requests.filter { $0.status == .awaitingApproval }.map(\.id))
            requests = try await model.jadeServer.perform { try await $0.requests() }
            error = nil
            // Something new arrived: fetch it from Jellyfin so "Apri e ascolta" works right away.
            if !Set(requests.filter { $0.status == .awaitingApproval }.map(\.id)).isSubset(of: previous) {
                model.syncInBackground()
            }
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
        .navigationTitle(request?.title ?? String(localized: "Richiesta"))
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
                    Text([request.year.map(String.init), request.source?.format.uppercased(), String(localized: "\(request.trackCount) brani")]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                    if request.user.id != model.jadeServer.link?.user.id, let name = request.user.name {
                        Text("Chiesto da \(name)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }

        Section {
            RequestStatusCard(request: request)
            if ![.failed, .cancelled, .rejected].contains(request.status) {
                RequestSteps(request: request)
            }
            if let source = request.source {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Copia scelta").font(.footnote).foregroundStyle(.secondary)
                    Text(source.folder).font(.subheadline).lineLimit(2)
                    Text("\(source.origin) · \(source.format.uppercased())").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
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
            case .failed where request.errorCode == "already_in_library":
                Button("Scarica comunque", systemImage: "arrow.down.circle") { act { try await $0.retry(id: request.id) } }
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
                        Text("\(candidate.trackCount) di \(request.trackCount) brani · \(ByteCountFormatter.string(fromByteCount: Int64(candidate.sizeBytes), countStyle: .file)) · \(candidate.origin)")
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

/// The big line on a request: an icon, what is happening, and one sentence of detail.
struct RequestStatusCard: View {
    let request: AlbumRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint == Color.jade ? Color.black : Color.white)
                    .frame(width: 40, height: 40)
                    .background(tint, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    if let detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if request.isWorking { ProgressView() }
            }
            if request.status == .downloading, let progress = request.progress {
                ProgressView(value: progress).tint(Color.jade)
            }
        }
        .padding(.vertical, 4)
    }

    private var when: String { AlbumRequest.relative(request.finishedDate) }

    private var title: String {
        switch request.status {
        case .queued: String(localized: "request.queued", defaultValue: "In coda")
        case .searching: String(localized: "Cerco una copia")
        case .needsPick: String(localized: "Scegli tu la copia")
        case .downloading: String(localized: "Download in corso")
        case .verifying: String(localized: "Controllo i file")
        case .importing: String(localized: "Lo metto in libreria")
        case .refreshing: String(localized: "Aggiorno Jellyfin")
        case .awaitingApproval: String(localized: "Da controllare")
        case .approved: String(localized: "Approvato")
        case .rejected: String(localized: "Scartato")
        case .failed: AlbumRequest.failureText(request.errorCode)
        case .cancelled: String(localized: "Annullato")
        case .unknown: request.state
        }
    }

    private var detail: String? {
        switch request.status {
        case .queued: return String(localized: "Parte appena si libera un posto: ne scarico due alla volta.")
        case .searching: return String(localized: "Di solito ci vuole meno di un minuto.")
        case .needsPick: return String(localized: "Nessuna copia era sicuramente giusta. Scegline una qui sotto.")
        case .downloading:
            if let detail = request.stepDetail, detail.hasPrefix("downloading:") {
                let counts = detail.dropFirst("downloading:".count).split(separator: "/")
                if counts.count == 2 { return String(localized: "\(String(counts[0])) di \(String(counts[1])) brani arrivati.") }
            }
            return String(localized: "Aspetto che chi lo condivide inizi a mandarlo.")
        case .verifying: return String(localized: "Brani, durate e formato.")
        case .importing: return String(localized: "Scrivo i tag e la copertina.")
        case .refreshing: return String(localized: "Gli chiedo di leggere la cartella nuova.")
        case .awaitingApproval: return String(localized: "Arrivato \(when). Ascoltalo e dimmi se va bene.")
        case .approved: return String(localized: "\(when.prefix(1).uppercased() + when.dropFirst()). Resta nella tua libreria.")
        case .rejected:
            let reason = request.rejectReason.map { String(localized: " Motivo: \($0).") } ?? ""
            return String(localized: "\(when.prefix(1).uppercased() + when.dropFirst()).\(reason) È nel cestino del server per 30 giorni.")
        case .failed: return request.errorMessage
        case .cancelled, .unknown: return nil
        }
    }

    private var symbol: String {
        switch request.status {
        case .queued: "clock"
        case .searching: "magnifyingglass"
        case .needsPick: "hand.point.up.left.fill"
        case .downloading: "arrow.down"
        case .verifying, .importing, .refreshing: "gearshape.fill"
        case .awaitingApproval: "ear.fill"
        case .approved: "checkmark"
        case .rejected, .cancelled: "xmark"
        case .failed: "exclamationmark"
        case .unknown: "questionmark"
        }
    }

    private var tint: Color {
        switch request.status {
        case .approved: .green
        case .rejected, .cancelled: .gray
        case .failed: .orange
        default: Color.jade
        }
    }
}

/// The road from request to library, one line per step: done, in progress, or still to come.
struct RequestSteps: View {
    let request: AlbumRequest

    private var reached: Int {
        switch request.status {
        case .queued, .unknown: 0
        case .searching, .needsPick: 1
        case .downloading: 2
        case .verifying: 3
        case .importing, .refreshing: 4
        case .awaitingApproval: 5
        case .approved: 6
        case .rejected, .failed, .cancelled: 0
        }
    }

    var body: some View {
        let checks = request.checks
        VStack(alignment: .leading, spacing: 0) {
            step(0, String(localized: "Copia trovata"), request.source.map(\.origin))
            step(1, String(localized: "Arrivata sul server"), nil)
            step(2, String(localized: "File controllati"),
                 checks?.tracksMatch == true && checks?.durationsOk == true ? String(localized: "Brani e durate corrispondono all'edizione") : nil)
            step(3, String(localized: "Messo in libreria"),
                 checks?.jellyfinRefreshed == false ? String(localized: "Jellyfin non ha risposto: lo troverà alla prossima scansione")
                     : checks?.tagged == true ? (checks?.cover == true ? String(localized: "Tag e copertina scritti") : String(localized: "Tag scritti")) : nil)
            step(4, String(localized: "Approvato da te"), nil, last: true)
        }
        .padding(.vertical, 4)
    }

    private func step(_ index: Int, _ title: String, _ note: String?, last: Bool = false) -> some View {
        let done = reached > index + 1 || (index == 4 && reached == 6)
        let current = !done && reached == index + 1
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(done ? Color.jade : Color.clear)
                        .overlay(Circle().strokeBorder(done || current ? Color.jade : Color.secondary.opacity(0.4), lineWidth: 2))
                        .frame(width: 20, height: 20)
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                    } else if current {
                        Circle().fill(Color.jade).frame(width: 8, height: 8)
                    }
                }
                if !last {
                    Rectangle()
                        .fill(done ? Color.jade : Color.secondary.opacity(0.3))
                        .frame(width: 2)
                        .frame(minHeight: 18)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(current ? .semibold : .regular))
                    .foregroundStyle(done || current ? Color.primary : Color.secondary)
                if let note {
                    Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, last ? 0 : 10)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? String(localized: "Fatto") : current ? String(localized: "In corso") : String(localized: "Da fare"))
    }
}
