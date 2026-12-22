import SwiftUI
import AVKit
import JadeCore
import JellyfinKit
import JadeServerKit

/// The system AirPlay button: pick AirPods, speakers, Apple TV…
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.activeTintColor = UIColor(Color.jade)
        view.tintColor = .label
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Lives in the tab bar's accessory slot (Liquid Glass). Tap opens the full player.
struct MiniPlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let open: () -> Void

    var body: some View {
        if model.jamGuest.isActive {
            JamMiniPlayer(inline: placement == .inline, open: open)
        } else {
            ownMusic
        }
    }

    private var ownMusic: some View {
        let player = model.player
        return HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Artwork(itemId: player.currentAlbum?.id, tag: player.currentAlbum?.imageTag, cornerRadius: 6, pixelSize: 120)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.current?.name ?? String(localized: "Niente in riproduzione"))
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if placement != .inline, let artist = player.current?.artistNames ?? player.current?.albumArtistName {
                            HStack(spacing: 5) {
                                if model.jamHost.isOpen { JamSymbol() }
                                Text(artist).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .font(.caption)
                        }
                    }
                    if placement == .inline, model.jamHost.isOpen { JamSymbol().font(.caption) }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)
            .accessibilityLabel(player.isPlaying ? String(localized: "Pausa") : String(localized: "Riproduci"))

            if placement != .inline, let track = player.current {
                Button {
                    Task { await model.toggleFavorite(track) }
                } label: {
                    Image(systemName: player.currentLiked ? "heart.fill" : "heart")
                        .font(.title3)
                        .foregroundStyle(player.currentLiked ? Color.accentColor : .primary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.currentLiked ? String(localized: "Non mi piace più") : String(localized: "Mi piace"))
            }

            if placement != .inline {
                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(!player.hasNext)
                .accessibilityLabel("Successivo")
            }
        }
        .padding(.horizontal, 12)
    }
}

/// Full-screen player in the Apple Music style. Three layouts share one screen:
/// the song (big cover), the queue and the lyrics. Switching moves the real cover and title
/// to the top with a spring, while the progress bar and controls stay put at the bottom.
struct PlayerView: View {
    enum Mode { case song, queue, lyrics }

    @Environment(AppModel.self) private var model
    @State private var scrubbing: Double?
    @State private var mode: Mode = Self.initialMode
    /// `-JadeDemoJamRoom` opens the player with the room's sheet on top (screenshots).
    @State private var showsJam = AppModel.isDemo && ProcessInfo.processInfo.arguments.contains("-JadeDemoJamRoom")
    @Namespace private var space

    /// `-JadeDemoPlayerMode queue|lyrics` opens the player on that view (screenshots).
    private static var initialMode: Mode {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-JadeDemoPlayerMode"), i + 1 < args.count else { return .song }
        switch args[i + 1] {
        case "queue": return .queue
        case "lyrics": return .lyrics
        default: return .song
        }
    }

    var body: some View {
        let player = model.player
        VStack(spacing: 0) {
            if model.jamHost.isOpen {
                JamBadge(count: model.jamHost.guests.count + 1) { showsJam = true }
                    .padding(.top, 24)
            }
            if mode == .song {
                Spacer(minLength: 12)
                cover(size: nil)
                    .frame(maxWidth: 360)
                    .scaleEffect(player.isPlaying ? 1 : 0.88)
                    .animation(.spring(duration: 0.45), value: player.isPlaying)
                Spacer(minLength: 24)
                HStack(alignment: .center) {
                    titleMenu(compact: false)
                    heart
                }
                .padding(.bottom, 20)
            } else {
                HStack(spacing: 14) {
                    cover(size: 64)
                    titleMenu(compact: true)
                    heart
                }
                .padding(.top, model.jamHost.isOpen ? 8 : 20)
                .padding(.bottom, 12)
                Group {
                    if mode == .queue {
                        QueueContent()
                    } else {
                        LyricsView()
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .frame(maxHeight: .infinity)
            }

            scrubber.padding(.top, mode == .song ? 0 : 8)
            controls.padding(.vertical, mode == .song ? 24 : 16)
            if mode == .song {
                // Lifts title, bar and controls a little off the bottom, to balance the screen.
                Spacer(minLength: 8).frame(maxHeight: 44)
            }
            bottomBar
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .background {
            Artwork(itemId: player.currentAlbum?.id, tag: player.currentAlbum?.imageTag, cornerRadius: 0, pixelSize: 200)
                .scaledToFill()
                .blur(radius: 60)
                .opacity(0.45)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showsJam) { JamHostSheet() }
    }

    private func toggle(_ target: Mode) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
            mode = mode == target ? .song : target
        }
    }

    private func cover(size: CGFloat?) -> some View {
        let player = model.player
        return Artwork(itemId: player.currentAlbum?.id, tag: player.currentAlbum?.imageTag,
                       cornerRadius: size == nil ? 14 : 8, pixelSize: 1000)
            .matchedGeometryEffect(id: "cover", in: space)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(size == nil ? 0.25 : 0.15), radius: size == nil ? 24 : 8, y: size == nil ? 12 : 4)
    }

    /// Tap the title for the song's menu: album, artist and the rest.
    private func titleMenu(compact: Bool) -> some View {
        let player = model.player
        return Menu {
            if let track = player.current {
                if track.albumId != nil {
                    Button("Vai all'album", systemImage: "square.stack") { model.openAlbum(of: track) }
                }
                Button("Vai all'artista", systemImage: "music.mic") { model.openArtist(of: track) }
                TrackActions(track: track, showsNavigation: false)
            }
            Divider()
            Button(model.jamHost.isOpen ? String(localized: "Ascolta insieme · \(model.jamHost.guests.count)") : String(localized: "Ascolta insieme"), systemImage: "person.2.wave.2") { showsJam = true }
        } label: {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                Text(player.current?.name ?? String(localized: "Niente in riproduzione"))
                    .font(compact ? .headline : .title2.bold())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.current?.artistNames ?? player.current?.albumArtistName ?? "")
                    .font(compact ? .subheadline : .title3)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .matchedGeometryEffect(id: "title", in: space, properties: .position)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(player.current == nil)
        .accessibilityHint("Apre il menu del brano")
    }

    @ViewBuilder private var heart: some View {
        let player = model.player
        if let track = player.current {
            let liked = player.currentLiked
            Button {
                Task { await model.toggleFavorite(track) }
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(Color.jade)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(liked ? String(localized: "Non mi piace più") : String(localized: "Mi piace"))
        }
    }

    private var scrubber: some View {
        let player = model.player
        return VStack(spacing: 6) {
            Slider(value: Binding(
                get: { scrubbing ?? player.currentTime },
                set: { scrubbing = $0 }
            ), in: 0...max(player.duration, 1)) { editing in
                if !editing, let value = scrubbing {
                    player.seek(to: value)
                    scrubbing = nil
                }
            }
            HStack {
                Text(Format.duration(scrubbing ?? player.currentTime))
                Spacer()
                Text("-" + Format.duration(max(player.duration - (scrubbing ?? player.currentTime), 0)))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        let player = model.player
        return HStack(spacing: 0) {
            ShuffleButton()
            Spacer(minLength: 8)
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(mode == .song ? .largeTitle : .title)
            }
            .accessibilityLabel("Precedente")
            Spacer(minLength: 8)
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: mode == .song ? 44 : 36))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 64, height: 56)
            }
            .accessibilityLabel(player.isPlaying ? String(localized: "Pausa") : String(localized: "Riproduci"))
            Spacer(minLength: 8)
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(mode == .song ? .largeTitle : .title)
            }
            .disabled(!player.canGoNext)
            .accessibilityLabel("Successivo")
            Spacer(minLength: 8)
            RepeatButton()
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .disabled(player.current == nil)
    }

    /// Lyrics on the left, AirPlay in the middle under the source, queue on the right.
    private var bottomBar: some View {
        let player = model.player
        return ZStack {
            VStack(spacing: 2) {
                Label(player.isLocal ? String(localized: "Sul dispositivo") : String(localized: "Streaming"),
                      systemImage: player.isLocal ? "arrow.down.circle.fill" : "dot.radiowaves.left.and.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                AirPlayButton()
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("AirPlay")
            }
            HStack {
                modeButton(.lyrics, systemImage: "quote.bubble", label: String(localized: "Testo"))
                Spacer()
                modeButton(.queue, systemImage: "list.bullet", label: String(localized: "In coda"))
            }
        }
    }

    private func modeButton(_ target: Mode, systemImage: String, label: String) -> some View {
        let active = mode == target
        return Button { toggle(target) } label: {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(active ? Color.black : Color.jade)
                .frame(width: 44, height: 44)
                .background(Circle().fill(active ? Color.jade : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// The queue inside the player: what's next, reorderable; swipe to remove.
struct QueueContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        List {
            Section {
                ForEach(Array(player.playQueue.upcoming.enumerated()), id: \.offset) { offset, track in
                    TrackRow(track: track, queue: player.queue, showsCover: true, swipes: false, showsMore: true,
                             onTap: { player.jump(to: player.index + 1 + offset) },
                             tag: player.suggestedIds.contains(track.id) ? String(localized: "Consigliato") : nil)
                    .padding(.vertical, 6)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }
                .onDelete { offsets in
                    for offset in offsets.sorted(by: >) { player.removeFromQueue(at: player.index + 1 + offset) }
                }
                .onMove { source, destination in player.moveUpcoming(from: source, to: destination) }
            } header: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Prossimi brani").font(.title3.bold()).foregroundStyle(.white)
                        Spacer()
                        Text(Format.totalMinutes(Array(player.playQueue.upcoming))).foregroundStyle(.secondary)
                    }
                    if player.shuffleMode == .smart {
                        Label("Casuale intelligente: ogni tre brani uno consigliato dalla tua libreria. Scorri per toglierlo.",
                              systemImage: "sparkles")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay {
            if player.playQueue.upcoming.isEmpty {
                ContentUnavailableView("Nient'altro in coda", systemImage: "list.bullet",
                                       description: Text("Tieni premuto un brano o scorri verso destra per aggiungerlo."))
            }
        }
    }
}

/// Shuffle off → on → smart, like Spotify. Smart adds suggested songs from your library to the queue.
struct ShuffleButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let mode = model.player.shuffleMode
        Button {
            model.player.cycleShuffle(smartAvailable: !model.isOffline)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "shuffle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(mode == .off ? Color.white.opacity(0.55) : Color.jade)
                if mode == .smart {
                    Image(systemName: "sparkle")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.jade)
                        .offset(x: 7, y: -7)
                }
            }
            .frame(width: 44, height: 44)
            .overlay(alignment: .bottom) { ActiveDot(visible: mode != .off) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(mode))
        .accessibilityHint("Tocca per cambiare")
    }

    static func label(_ mode: PlayerModel.ShuffleMode) -> String {
        switch mode {
        case .off: String(localized: "Casuale disattivato")
        case .on: String(localized: "Casuale")
        case .smart: String(localized: "Casuale intelligente")
        }
    }
}

/// Repeat the whole queue → the song → off.
struct RepeatButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let mode = model.player.repeatMode
        Button {
            model.player.cycleRepeat()
        } label: {
            Image(systemName: mode == .one ? "repeat.1" : "repeat")
                .font(.title3.weight(.semibold))
                .foregroundStyle(mode == .off ? Color.white.opacity(0.55) : Color.jade)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottom) { ActiveDot(visible: mode != .off) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(mode))
        .accessibilityHint("Tocca per cambiare")
    }

    static func label(_ mode: PlayerModel.RepeatMode) -> String {
        switch mode {
        case .off: String(localized: "Ripeti disattivato")
        case .all: String(localized: "Ripeti tutto")
        case .one: String(localized: "Ripeti il brano")
        }
    }
}

/// The small dot under shuffle and repeat when they are on, as on Spotify.
private struct ActiveDot: View {
    let visible: Bool
    var body: some View {
        Circle().fill(Color.jade).frame(width: 4, height: 4).opacity(visible ? 1 : 0).offset(y: 2)
    }
}

/// Lyrics from Jellyfin. Synced lyrics follow the song: the current line lights up and scrolls to the middle,
/// and tapping a line jumps there.
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    @State private var lyrics: Lyrics?
    @State private var loading = true
    /// Jade-Server's opinion on these lyrics: a warning shows when they are probably another song's.
    @State private var report: LyricsReport?
    /// When these lyrics appeared on screen, to tell the server they were closed at once.
    @State private var shownAt: Date?
    @State private var shownTrackId: String?

    /// Lyrics closed sooner than this count as a hint that they may be wrong (the server needs several).
    static let quickClose: TimeInterval = 4

    var body: some View {
        let player = model.player
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let lyrics {
                let active = lyrics.activeLine(at: player.currentTime + 0.2)
                VStack(alignment: .leading, spacing: 0) {
                    if let report, report.isDoubtful {
                        DoubtfulLyricsNote(text: report.explanation)
                            .padding(.top, 12)
                    }
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 22) {
                                ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                                    LyricLine(text: line.text, state: lineState(index, active: active, synced: lyrics.isSynced))
                                        .id(index)
                                        .onTapGesture {
                                            if let start = line.start, lyrics.isSynced { player.seek(to: start) }
                                        }
                                }
                            }
                            .padding(.vertical, 40)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                                     .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .onChange(of: active) { _, value in
                            guard let value else { return }
                            withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { proxy.scrollTo(value, anchor: UnitPoint(x: 0, y: 0.35)) }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Nessun testo", systemImage: "quote.bubble",
                                       description: Text(model.isOffline ? String(localized: "I testi si caricano quando sei online.") : String(localized: "Jellyfin non ha il testo di questo brano.")))
            }
        }
        .task(id: player.current?.id) {
            loading = true
            report = nil
            lyrics = await model.lyrics(for: player.current)
            loading = false
            shownAt = lyrics == nil ? nil : Date()
            shownTrackId = lyrics == nil ? nil : player.current?.id
            if lyrics != nil, let id = player.current?.id, model.jadeServer.isConnected, !model.isOffline {
                report = try? await model.jadeServer.lyricsReport(trackId: id)
            }
        }
        .onDisappear { hintIfClosedAtOnce() }
    }

    /// Lyrics opened and closed within a few seconds: Jade-Server is told, without asking the person. On its own
    /// it means nothing; from two people, or on three days, the server checks the song again.
    private func hintIfClosedAtOnce() {
        guard let shownAt, let id = shownTrackId, Date().timeIntervalSince(shownAt) < Self.quickClose,
              model.jadeServer.isConnected, !model.isOffline, !AppModel.isDemo else { return }
        let server = model.jadeServer
        Task { try? await server.sendLyricsSignal(trackId: id) }
    }

    private func lineState(_ index: Int, active: Int?, synced: Bool) -> LyricLine.State {
        guard synced else { return .plain }
        guard let active else { return .upcoming }
        return index == active ? .active : (index < active ? .past : .upcoming)
    }
}

/// A small warning above lyrics that Jade-Server thinks belong to another song or version.
private struct DoubtfulLyricsNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.jade)
            VStack(alignment: .leading, spacing: 2) {
                Text("Forse non è il testo giusto").font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct LyricLine: View {
    enum State { case active, past, upcoming, plain }
    let text: String
    let state: State

    var body: some View {
        Text(text.isEmpty ? "♪" : text)
            .font(.system(size: 30, weight: .bold))
            .foregroundStyle(.white.opacity(opacity))
            .blur(radius: state == .past || state == .upcoming ? 0.6 : 0)
            .scaleEffect(state == .active ? 1 : 0.96, anchor: .leading)
            .animation(.easeOut(duration: 0.35), value: state)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var opacity: Double {
        switch state {
        case .active, .plain: 1
        case .past: 0.3
        case .upcoming: 0.45
        }
    }
}
