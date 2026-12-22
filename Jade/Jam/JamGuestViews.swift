import SwiftUI
import JadeJam

/// The small sign that a Jam is on: next to the song in the mini player.
struct JamSymbol: View {
    var body: some View {
        Image(systemName: "person.2.wave.2.fill")
            .foregroundStyle(Color.jade)
            .accessibilityLabel("Jam attiva")
    }
}

/// The same sign at the top of the player. Tap for who is in and the invite.
struct JamBadge: View {
    /// Everyone in the room, host included.
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                JamSymbol().accessibilityHidden(true)
                Text("Jam attiva")
                Text("\(count)").foregroundStyle(.white.opacity(0.6)).monospacedDigit()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white.opacity(0.12), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Jam attiva, \(count) in ascolto")
    }
}

/// A cover received from the host (the guest may have no server at all).
struct JamArtwork: View {
    @Environment(AppModel.self) private var model
    let albumId: String?
    var cornerRadius: CGFloat = 8

    var body: some View {
        Artwork.color(for: albumId ?? "")
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = albumId.flatMap({ model.jamGuest.covers[$0] }) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if AppModel.isDemo {
                    DemoArt(id: albumId ?? "")
                } else {
                    Image(systemName: "music.note").font(.title2).foregroundStyle(.white.opacity(0.6))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
            .task(id: albumId) { if let albumId { model.jamGuest.askCover(albumId) } }
    }
}

/// The mini player while in someone else's Jam: the same as always, with the room's song and the sign.
struct JamMiniPlayer: View {
    @Environment(AppModel.self) private var model
    let inline: Bool
    let open: () -> Void

    var body: some View {
        let guest = model.jamGuest
        let track = guest.state?.current
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 10) {
                    JamArtwork(albumId: track?.albumId, cornerRadius: 6).frame(width: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(track?.name ?? (guest.state == nil ? String(localized: "Mi collego…") : String(localized: "Niente in riproduzione")))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if !inline {
                            HStack(spacing: 5) {
                                JamSymbol()
                                Text(track?.artist ?? guest.state.map { String(localized: "Con \($0.hostName)") } ?? "Jam")
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .font(.caption)
                        }
                    }
                    Spacer(minLength: 0)
                    if inline { JamSymbol().font(.caption) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            JamPlayButton(size: 20)
                .frame(width: 36, height: 36)
        }
        .padding(.horizontal, 12)
    }
}

/// Play and pause for this phone only: the room goes on, and playing again catches up with it.
private struct JamPlayButton: View {
    @Environment(AppModel.self) private var model
    let size: CGFloat

    var body: some View {
        let guest = model.jamGuest
        Button { guest.togglePlayHere() } label: {
            Image(systemName: guest.isSounding ? "pause.fill" : "play.fill")
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Paused by the host: only the host can start it again.
        .disabled(guest.state?.isPlaying != true && !guest.player.isMuted)
        .accessibilityLabel(guest.isSounding ? String(localized: "Pausa su questo dispositivo") : String(localized: "Riproduci"))
    }
}

/// The full player while in someone else's Jam. Same layout as `PlayerView`; what only the host can do
/// (skip, seek, shuffle) is left out.
struct JamGuestPlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showsQueue = ProcessInfo.processInfo.arguments.contains("queue")
    @State private var showsRoom = false
    @State private var searching = false
    @Namespace private var space

    var body: some View {
        let guest = model.jamGuest
        Group {
            switch guest.status {
            case .ended(let reason):
                ContentUnavailableView {
                    Label("Jam finita", systemImage: "person.2.slash")
                } description: {
                    Text(reason)
                } actions: {
                    Button("Chiudi") {
                        guest.dismiss()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(.black)
                }
            default:
                if let state = guest.state {
                    player(state)
                } else {
                    connecting
                }
            }
        }
        .background {
            JamArtwork(albumId: guest.state?.current?.albumId, cornerRadius: 0)
                .scaledToFill()
                .blur(radius: 60)
                .opacity(guest.state == nil ? 0 : 0.45)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $searching) { JamSearchSheet() }
        .sheet(isPresented: $showsRoom) { JamRoomSheet() }
    }

    private var connecting: some View {
        VStack(spacing: 16) {
            ProgressView()
            if case .connecting(let hostName) = model.jamGuest.status {
                Text("Mi collego a \(hostName ?? String(localized: "chi ti ha invitato"))…").foregroundStyle(.secondary)
            }
            Button("Annulla") { Task { await model.jamGuest.leave() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func player(_ state: JamRoomState) -> some View {
        let sounding = model.jamGuest.isSounding
        return VStack(spacing: 0) {
            JamBadge(count: state.guests.count + 1) { showsRoom = true }
                .padding(.top, 24)
            if showsQueue {
                HStack(spacing: 14) {
                    cover(state, size: 64)
                    title(state, compact: true)
                    addButton
                }
                .padding(.top, 8)
                .padding(.bottom, 12)
                JamQueueContent(state: state, add: { searching = true })
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 12)
                cover(state, size: nil)
                    .frame(maxWidth: 360)
                    .scaleEffect(sounding ? 1 : 0.88)
                    .animation(.spring(duration: 0.45), value: sounding)
                Spacer(minLength: 24)
                HStack(alignment: .center) {
                    title(state, compact: false)
                    addButton
                }
                .padding(.bottom, 20)
            }
            progress(state).padding(.top, showsQueue ? 8 : 0)
            JamPlayButton(size: showsQueue ? 36 : 44)
                .foregroundStyle(.white)
                .frame(width: 64, height: 56)
                .padding(.vertical, showsQueue ? 16 : 24)
            if !showsQueue { Spacer(minLength: 8).frame(maxHeight: 44) }
            bottomBar(state)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
    }

    private func cover(_ state: JamRoomState, size: CGFloat?) -> some View {
        JamArtwork(albumId: state.current?.albumId, cornerRadius: size == nil ? 14 : 8)
            .matchedGeometryEffect(id: "cover", in: space)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(size == nil ? 0.25 : 0.15), radius: size == nil ? 24 : 8, y: size == nil ? 12 : 4)
    }

    private func title(_ state: JamRoomState, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            Text(state.current?.name ?? String(localized: "Niente in riproduzione"))
                .font(compact ? .headline : .title2.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(state.current?.artist ?? "")
                .font(compact ? .subheadline : .title3)
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
        }
        .matchedGeometryEffect(id: "title", in: space, properties: .position)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addButton: some View {
        Button { searching = true } label: {
            Image(systemName: "plus")
                .font(.title2)
                .foregroundStyle(Color.jade)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Aggiungi un brano alla coda")
    }

    private func progress(_ state: JamRoomState) -> some View {
        let duration = state.current?.durationSeconds ?? 0
        return TimelineView(.periodic(from: .now, by: 1)) { _ in
            let position = min(state.expectedPosition(atHostTimeMs: model.jamGuest.hostTimeNowMs), max(duration, 0))
            VStack(spacing: 10) {
                ProgressView(value: position, total: max(duration, 1)).tint(Color.jade)
                HStack {
                    Text(Format.duration(position))
                    Spacer()
                    Text("-" + Format.duration(max(duration - position, 0)))
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }
        }
    }

    private func bottomBar(_ state: JamRoomState) -> some View {
        ZStack {
            VStack(spacing: 2) {
                Text(note(state))
                    .font(.caption)
                    .foregroundStyle(model.jamGuest.player.problem == nil ? Color.secondary : .orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 52)
                AirPlayButton()
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("AirPlay")
            }
            HStack {
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { showsQueue.toggle() }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(showsQueue ? Color.black : Color.jade)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(showsQueue ? Color.jade : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("In coda")
                .accessibilityAddTraits(showsQueue ? .isSelected : [])
            }
        }
    }

    /// One quiet line: whose music it is, or why it isn't heard.
    private func note(_ state: JamRoomState) -> String {
        let player = model.jamGuest.player
        if let problem = player.problem { return problem }
        if player.isMuted { return String(localized: "In pausa solo qui") }
        if state.current != nil, !state.isPlaying { return String(localized: "\(state.hostName) ha messo in pausa") }
        return String(localized: "Con \(state.hostName)")
    }
}

/// The room's queue, drawn like the usual one: swipe to remove, drag to move, "…" for the rest.
private struct JamQueueContent: View {
    @Environment(AppModel.self) private var model
    let state: JamRoomState
    let add: () -> Void

    var body: some View {
        let guest = model.jamGuest
        let base = (state.currentIndex ?? -1) + 1
        List {
            Section {
                ForEach(Array(state.upcoming.enumerated()), id: \.offset) { offset, track in
                    HStack(spacing: 4) {
                        JamTrackRow(track: track, addedBy: state.addedBy.indices.contains(base + offset) ? state.addedBy[base + offset] : nil)
                        Menu {
                            if offset > 0 {
                                Button("Suona dopo questo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                                    guest.send(.move(from: offset, to: 0, trackId: track.id))
                                }
                            }
                            Button("Togli dalla coda", systemImage: "minus.circle", role: .destructive) {
                                guest.send(.remove(position: base + offset, trackId: track.id))
                            }
                        } label: {
                            Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Altro")
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }
                .onDelete { offsets in
                    for offset in offsets.sorted(by: >) where state.queue.indices.contains(base + offset) {
                        guest.send(.remove(position: base + offset, trackId: state.queue[base + offset].id))
                    }
                }
                .onMove { source, destination in
                    guard let from = source.first, state.queue.indices.contains(base + from) else { return }
                    guest.send(.move(from: from, to: destination, trackId: state.queue[base + from].id))
                }
            } header: {
                Text("Prossimi brani").font(.title3.bold()).foregroundStyle(.white).textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay {
            if state.upcoming.isEmpty {
                ContentUnavailableView {
                    Label("Nient'altro in coda", systemImage: "list.bullet")
                } actions: {
                    Button("Aggiungi un brano", action: add)
                }
            }
        }
    }
}

struct JamTrackRow: View {
    let track: JamTrack
    var addedBy: String?

    var body: some View {
        HStack(spacing: 12) {
            JamArtwork(albumId: track.albumId, cornerRadius: 4).frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).lineLimit(1)
                if let artist = track.artist {
                    Text(artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                if let addedBy {
                    Text("Aggiunto da \(addedBy)").font(.caption).foregroundStyle(Color.jade).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// Who is in the room, how the phones are connected, and the way out.
private struct JamRoomSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let guest = model.jamGuest
        NavigationStack {
            List {
                if let state = guest.state {
                    Section {
                        Label("\(state.hostName) (ospita)", systemImage: "music.note.house.fill")
                        ForEach(state.guests) { person in
                            Label(person.id == guest.myId ? String(localized: "\(person.name) (tu)") : person.name, systemImage: "person.fill")
                        }
                    } header: {
                        Text("In ascolto")
                    } footer: {
                        Text("Play, pausa e salti per tutti li decide \(state.hostName). Tu puoi cambiare la coda, e mettere in pausa solo qui.")
                    }
                }
                if let link = guest.linkInfo {
                    Section("Collegamento") { Text(link).foregroundStyle(.secondary) }
                }
                Section {
                    Button("Esci dalla Jam", role: .destructive) {
                        dismiss()
                        Task { await guest.leave() }
                    }
                }
            }
            .navigationTitle("Jam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
