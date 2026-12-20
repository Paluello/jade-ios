import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import JadeJam

// MARK: - Host

/// Opens the room, shows the invite (QR and link) and who is in.
struct JamHostSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        let host = model.jamHost
        NavigationStack {
            Form {
                switch host.status {
                case .off, .failed:
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Ascolta insieme", systemImage: "person.2.wave.2.fill")
                                .font(.title3.bold())
                                .foregroundStyle(Color.jade)
                            Text("Fino a \(Jam.maxGuests) amici sentono quello che ascolti tu, nello stesso momento, anche da casa loro. Vedono la coda e possono aggiungere, togliere e spostare i brani.")
                            Text("La musica parte da questo iPhone: tienilo acceso e collegato. Se non sei a casa, si possono ascoltare solo i brani scaricati.")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                    if case .failed(let message) = host.status {
                        Section { Text(message).foregroundStyle(.orange) }
                    }
                    Section {
                        Button {
                            Task { await host.open() }
                        } label: {
                            Label("Apri la stanza", systemImage: "dot.radiowaves.left.and.right")
                        }
                    }
                case .starting:
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Apro la stanza…")
                        }
                    }
                case .open(let invite):
                    Section {
                        VStack(spacing: 14) {
                            JamQRCode(text: invite.absoluteString)
                                .frame(width: 220, height: 220)
                            Text("Inquadra con la fotocamera dell'iPhone di chi vuoi invitare. Serve Jade installata.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        ShareLink(item: invite.absoluteString, subject: Text("Ascolta insieme su Jade"),
                                  message: Text("Apri Jade, tocca \"Entra con un invito\" e incolla questo codice.")) {
                            Label("Manda l'invito", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.string = invite.absoluteString
                            copied = true
                        } label: {
                            Label(copied ? "Invito copiato" : "Copia l'invito", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    } footer: {
                        Text("L'invito vale finché la stanza è aperta.")
                    }
                    Section("In ascolto (\(host.guests.count) di \(Jam.maxGuests))") {
                        if host.guests.isEmpty {
                            Text("Ancora nessuno").foregroundStyle(.secondary)
                        }
                        ForEach(host.guests) { guest in
                            Label(guest.name, systemImage: "person.fill")
                                .swipeActions {
                                    Button("Fai uscire", role: .destructive) { Task { await host.remove(guest) } }
                                }
                        }
                    }
                    Section {
                        Button("Chiudi la stanza", role: .destructive) {
                            Task { await host.close() }
                        }
                    }
                }
            }
            .navigationTitle("Ascolta insieme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
        }
    }
}

struct JamQRCode: View {
    let text: String

    var body: some View {
        if let image = Self.make(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16).fill(.white))
                .accessibilityLabel("Codice QR dell'invito")
        }
    }

    static func make(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Joining

/// Asks the guest's name and, when not opened from a link, the invite.
struct JamJoinSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var inviteText: String
    @State private var name: String
    private let fromLink: Bool

    init(invite: JamInvite.Parsed?, defaultName: String) {
        _inviteText = State(initialValue: invite.map { JamInvite.link(ticket: $0.ticket, hostName: $0.hostName ?? "").absoluteString } ?? "")
        let saved = UserDefaults.standard.string(forKey: JamNetwork.nameKey) ?? ""
        _name = State(initialValue: saved.isEmpty ? defaultName : saved)
        fromLink = invite != nil
    }

    private var parsed: JamInvite.Parsed? { JamInvite.parse(inviteText) }

    var body: some View {
        NavigationStack {
            Form {
                if let host = parsed?.hostName, !host.isEmpty {
                    Section {
                        Label("\(host) ti invita ad ascoltare insieme", systemImage: "person.2.wave.2.fill")
                            .foregroundStyle(Color.jade)
                    }
                }
                Section {
                    TextField("Il tuo nome", text: $name)
                        .textContentType(.givenName)
                } header: {
                    Text("Come ti vedono gli altri")
                }
                if !fromLink {
                    Section {
                        TextField("Incolla l'invito", text: $inviteText, axis: .vertical)
                            .lineLimit(3...6)
                            .font(.footnote.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        if let pasted = UIPasteboard.general.string, JamInvite.parse(pasted) != nil, inviteText.isEmpty {
                            Button("Incolla dagli appunti", systemImage: "doc.on.clipboard") { inviteText = pasted }
                        }
                    } header: {
                        Text("Invito")
                    } footer: {
                        Text("Chi ti invita lo trova in Ascolta insieme. Se inquadri il suo codice QR con la fotocamera, Jade si apre da sola.")
                    }
                }
                Section {
                    Button {
                        guard let invite = parsed else { return }
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        UserDefaults.standard.set(cleanName, forKey: JamNetwork.nameKey)
                        model.player.pause()
                        dismiss()
                        Task { await model.jamGuest.join(invite, name: cleanName) }
                    } label: {
                        Label("Entra nella stanza", systemImage: "arrow.right.circle.fill")
                    }
                    .disabled(parsed == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle("Entra con un invito")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
        }
    }
}

// MARK: - Guest

/// The room as a guest sees it: the song playing, the queue (editable) and a search in the host's library.
struct JamGuestScreen: View {
    @Environment(AppModel.self) private var model
    @State private var searching = false

    var body: some View {
        let guest = model.jamGuest
        NavigationStack {
            Group {
                switch guest.status {
                case .connecting(let hostName):
                    VStack(spacing: 16) {
                        ProgressView()
                        Text("Mi collego a \(hostName ?? "chi ti ha invitato")…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ended(let reason):
                    ContentUnavailableView {
                        Label("Fine dell'ascolto insieme", systemImage: "person.2.slash")
                    } description: {
                        Text(reason)
                    } actions: {
                        Button("Chiudi") { guest.dismiss() }
                            .buttonStyle(.borderedProminent)
                    }
                default:
                    if let state = guest.state {
                        JamRoomContent(state: state, searching: $searching)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .navigationTitle(guest.state.map { "Con \($0.hostName)" } ?? "Ascolta insieme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if guest.isActive {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Esci", role: .destructive) { Task { await guest.leave() } }
                    }
                }
                if guest.state != nil, guest.status == .joined {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Aggiungi", systemImage: "plus") { searching = true }
                    }
                }
            }
            .sheet(isPresented: $searching) { JamSearchSheet() }
        }
    }
}

private struct JamRoomContent: View {
    @Environment(AppModel.self) private var model
    let state: JamRoomState
    @Binding var searching: Bool

    var body: some View {
        let guest = model.jamGuest
        List {
            Section {
                VStack(spacing: 14) {
                    cover(state.current?.albumId, size: 240)
                    VStack(spacing: 4) {
                        Text(state.current?.name ?? "Niente in riproduzione")
                            .font(.title3.bold())
                            .multilineTextAlignment(.center)
                        Text(state.current?.artist ?? "")
                            .foregroundStyle(.secondary)
                    }
                    if let duration = state.current?.durationSeconds, duration > 0 {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let position = state.expectedPosition(atHostTimeMs: guest.hostTimeNowMs)
                            VStack(spacing: 4) {
                                ProgressView(value: min(position, duration), total: duration)
                                    .tint(Color.jade)
                                HStack {
                                    Text(Format.duration(position))
                                    Spacer()
                                    Text(Format.duration(duration))
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack(spacing: 24) {
                        Button {
                            guest.player.toggleMute(state: guest.state, hostNowMs: guest.hostTimeNowMs)
                        } label: {
                            Label(guest.player.isMuted ? "Riattiva l'audio" : "Silenzia qui",
                                  systemImage: guest.player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        }
                        .buttonStyle(.bordered)
                        if !state.isPlaying {
                            Label("In pausa", systemImage: "pause.fill").foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline)
                    // A check line: how the phones are connected and what the player is doing.
                    VStack(spacing: 2) {
                        if let problem = guest.player.problem {
                            Text(problem).foregroundStyle(.orange)
                        } else if state.isPlaying, !guest.player.isMuted {
                            Text(guest.player.isPlaying ? "Musica in arrivo" : "Carico il brano…")
                        }
                        if let link = guest.linkInfo { Text(link) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            } footer: {
                Text("Play, pausa e salti li decide \(state.hostName). Tu puoi cambiare la coda: tieni premuto un brano, scorrilo, o tocca Modifica per spostarli.")
            }

            Section {
                if state.upcoming.isEmpty {
                    Button("Aggiungi un brano", systemImage: "plus") { searching = true }
                }
                ForEach(Array(state.upcoming.enumerated()), id: \.offset) { offset, track in
                    let position = (state.currentIndex ?? -1) + 1 + offset
                    // Long press or swipe: the same moves as in your own queue, without entering edit mode.
                    JamTrackRow(track: track, addedBy: state.addedBy.indices.contains(position) ? state.addedBy[position] : nil)
                        .contextMenu {
                            if offset > 0 {
                                Button("Suona dopo questo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                    guest.send(.move(from: offset, to: 0, trackId: track.id))
                                }
                            }
                            Button("Togli dalla coda", systemImage: "minus.circle", role: .destructive) {
                                guest.send(.remove(position: position, trackId: track.id))
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if offset > 0 {
                                Button("Suona dopo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                    guest.send(.move(from: offset, to: 0, trackId: track.id))
                                }
                                .tint(Color.jade)
                            }
                        }
                }
                .onDelete { offsets in
                    let base = (state.currentIndex ?? -1) + 1
                    for offset in offsets.sorted(by: >) {
                        let position = base + offset
                        guard state.queue.indices.contains(position) else { continue }
                        guest.send(.remove(position: position, trackId: state.queue[position].id))
                    }
                }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    let upcoming = Array(state.upcoming)
                    guard upcoming.indices.contains(from) else { return }
                    guest.send(.move(from: from, to: destination, trackId: upcoming[from].id))
                }
            } header: {
                HStack {
                    Text("Prossimi")
                    Spacer()
                    if !state.upcoming.isEmpty { EditButton().font(.subheadline.bold()).textCase(nil) }
                }
            }

            Section("In ascolto") {
                Label("\(state.hostName) (ospita)", systemImage: "music.note.house.fill")
                ForEach(state.guests) { person in
                    Label(person.id == guest.myId ? "\(person.name) (tu)" : person.name, systemImage: "person.fill")
                }
            }
        }
    }

    @ViewBuilder private func cover(_ albumId: String?, size: CGFloat) -> some View {
        let image = albumId.flatMap { model.jamGuest.covers[$0] }
        ZStack {
            RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.08))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: 54)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

private struct JamTrackRow: View {
    let track: JamTrack
    var addedBy: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.name).lineLimit(1)
            HStack(spacing: 6) {
                if let artist = track.artist { Text(artist).lineLimit(1) }
                if let addedBy {
                    Text("· aggiunta da \(addedBy)").foregroundStyle(Color.jade.opacity(0.8)).lineLimit(1)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// Search in the host's library; a song or an album goes next or at the end of the queue.
private struct JamSearchSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var tracks: [JamTrack] = []
    @State private var albums: [JamAlbum] = []
    @State private var added: String?

    var body: some View {
        let guest = model.jamGuest
        NavigationStack {
            List {
                if let added {
                    Label(added, systemImage: "checkmark.circle.fill").foregroundStyle(Color.jade)
                }
                if !albums.isEmpty {
                    Section(text.isEmpty ? "Aggiunti di recente" : "Album") {
                        ForEach(albums) { album in
                            NavigationLink {
                                JamAlbumList(album: album) { message in added = message }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.name).lineLimit(1)
                                    Text([album.artist, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !tracks.isEmpty {
                    Section("Brani") {
                        ForEach(tracks) { track in
                            Menu {
                                Button("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                    guest.send(.add(tracks: [track], next: true))
                                    added = "\"\(track.name)\" suona dopo questo"
                                }
                                Button("Aggiungi in fondo", systemImage: "text.append") {
                                    guest.send(.add(tracks: [track], next: false))
                                    added = "\"\(track.name)\" aggiunta in coda"
                                }
                            } label: {
                                JamTrackRow(track: track)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .overlay {
                if tracks.isEmpty, albums.isEmpty {
                    if text.isEmpty {
                        ContentUnavailableView("Cerca nella musica di \(guest.state?.hostName ?? "chi ospita")",
                                               systemImage: "magnifyingglass", description: Text("Brani, album e artisti della sua libreria."))
                    } else {
                        ContentUnavailableView.search(text: text)
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Brani, album, artisti")
            .task(id: text) {
                // Empty: the host's latest albums, to pick from without typing.
                let query = text
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled else { return }
                let results = await guest.search(query)
                guard !Task.isCancelled else { return }
                tracks = results.tracks
                albums = results.albums
            }
            .navigationTitle("Aggiungi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } }
            }
        }
    }
}

private struct JamAlbumList: View {
    @Environment(AppModel.self) private var model
    let album: JamAlbum
    let onAdded: (String) -> Void
    @State private var tracks: [JamTrack]?

    var body: some View {
        let guest = model.jamGuest
        List {
            if let tracks {
                Section {
                    Button("Aggiungi tutto in coda", systemImage: "text.append") {
                        guest.send(.add(tracks: tracks, next: false))
                        onAdded("\"\(album.name)\" aggiunto in coda")
                    }
                    Button("Riproduci tutto dopo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        guest.send(.add(tracks: tracks, next: true))
                        onAdded("\"\(album.name)\" suona dopo questo")
                    }
                }
                Section {
                    ForEach(tracks) { track in
                        Button {
                            guest.send(.add(tracks: [track], next: false))
                            onAdded("\"\(track.name)\" aggiunta in coda")
                        } label: {
                            JamTrackRow(track: track)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Tocca un brano per aggiungerlo in coda.")
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(album.name)
        .task { tracks = await guest.tracks(ofAlbum: album.id) }
    }
}

// MARK: - Settings

/// Account › Ascolta insieme: open a room, join one, and the relay of your own.
struct JamSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage(JamNetwork.relayKey) private var relay = ""
    @State private var showsHost = false
    @State private var showsJoin = false

    var body: some View {
        Section {
            Button {
                showsHost = true
            } label: {
                Label(model.jamHost.isOpen ? "Stanza aperta · \(model.jamHost.guests.count) in ascolto" : "Apri una stanza",
                      systemImage: "person.2.wave.2.fill")
            }
            Button("Entra con un invito", systemImage: "ticket") { showsJoin = true }
                .disabled(model.jamHost.isOpen)
            TextField("Relay personale (facoltativo)", text: $relay)
                .font(.footnote)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        } header: {
            Text("Ascolta insieme")
        } footer: {
            Text("Gli iPhone si collegano direttamente quando la rete lo permette, altrimenti passano per i relay gratuiti di iroh. Il relay personale serve solo se ne hai uno tuo.")
        }
        .sheet(isPresented: $showsHost) { JamHostSheet() }
        .sheet(isPresented: $showsJoin) { JamJoinSheet(invite: nil, defaultName: model.session?.userName ?? "") }
    }
}
