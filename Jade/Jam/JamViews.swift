import AVFoundation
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
                            Label(copied ? String(localized: "Invito copiato") : String(localized: "Copia l'invito"), systemImage: copied ? "checkmark" : "doc.on.doc")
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
                    Section("Audio su questo dispositivo") { JamHostAudioRow() }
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

/// What this device's own player is doing and where the sound goes, for when the friends hear the music
/// and the host doesn't.
private struct JamHostAudioRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let line = status
            Label(line.text, systemImage: line.icon)
                .foregroundStyle(line.warns ? Color.orange : .secondary)
        }
    }

    private var status: (text: String, icon: String, warns: Bool) {
        let player = model.player
        let audio = AVAudioSession.sharedInstance()
        if player.current == nil { return (String(localized: "Niente in riproduzione: scegli un brano"), "music.note", false) }
        if let problem = player.problem { return (String(localized: "Non si sente: \(problem)"), "exclamationmark.triangle.fill", true) }
        if !player.isPlaying { return (String(localized: "In pausa"), "pause.fill", false) }
        if player.isStalled { return (String(localized: "Carico il brano…"), "hourglass", false) }
        if audio.outputVolume == 0 { return (String(localized: "Il volume è a zero"), "speaker.slash.fill", true) }
        let output = audio.currentRoute.outputs.map(\.portName).joined(separator: ", ")
        return (output.isEmpty ? String(localized: "In riproduzione") : String(localized: "Si sente da: \(output)"), "speaker.wave.2.fill", false)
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

// MARK: - Adding songs

/// Search in the host's library; a song or an album goes next or at the end of the queue.
struct JamSearchSheet: View {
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
                    Section(text.isEmpty ? String(localized: "Aggiunti di recente") : String(localized: "Album")) {
                        ForEach(albums) { album in
                            NavigationLink {
                                JamAlbumList(album: album) { message in added = message }
                            } label: {
                                HStack(spacing: 12) {
                                    JamArtwork(albumId: album.id, cornerRadius: 4).frame(width: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.name).lineLimit(1)
                                        Text([album.artist, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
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
                                    added = String(localized: "\"\(track.name)\" suona dopo questo")
                                }
                                Button("Aggiungi in fondo", systemImage: "text.append") {
                                    guest.send(.add(tracks: [track], next: false))
                                    added = String(localized: "\"\(track.name)\" aggiunta in coda")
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
                        ContentUnavailableView("Cerca nella musica di \(guest.state?.hostName ?? String(localized: "chi ospita"))",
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
                        onAdded(String(localized: "\"\(album.name)\" aggiunto in coda"))
                    }
                    Button("Riproduci tutto dopo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        guest.send(.add(tracks: tracks, next: true))
                        onAdded(String(localized: "\"\(album.name)\" suona dopo questo"))
                    }
                }
                Section {
                    ForEach(tracks) { track in
                        Button {
                            guest.send(.add(tracks: [track], next: false))
                            onAdded(String(localized: "\"\(track.name)\" aggiunta in coda"))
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
