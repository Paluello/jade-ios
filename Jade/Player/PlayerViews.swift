import SwiftUI
import AVKit
import JadeCore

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
        let player = model.player
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Artwork(itemId: player.currentAlbum?.id, tag: player.currentAlbum?.imageTag, cornerRadius: 6, pixelSize: 120)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.current?.name ?? "Niente in riproduzione")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if placement != .inline, let artist = player.current?.artistNames ?? player.current?.albumArtistName {
                            Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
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
            .accessibilityLabel(player.isPlaying ? "Pausa" : "Riproduci")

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
                .accessibilityLabel(player.currentLiked ? "Non mi piace più" : "Mi piace")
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

/// Full-screen player in the Apple Music style: big cover, title, progress, controls.
struct PlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var scrubbing: Double?
    @State private var showsQueue = false

    var body: some View {
        let player = model.player
        VStack(spacing: 28) {
            Spacer(minLength: 12)
            Artwork(itemId: player.currentAlbum?.id, tag: player.currentAlbum?.imageTag, cornerRadius: 14, pixelSize: 1000)
                .frame(maxWidth: 360)
                .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1 : 0.88)
                .animation(.spring(duration: 0.45), value: player.isPlaying)

            HStack(alignment: .center) {
                // Tap the title for the song's menu: album, artist and the rest.
                Menu {
                    if let track = player.current {
                        if track.albumId != nil {
                            Button("Vai all'album", systemImage: "square.stack") { model.openAlbum(of: track) }
                        }
                        Button("Vai all'artista", systemImage: "music.mic") { model.openArtist(of: track) }
                        TrackActions(track: track, showsNavigation: false)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(player.current?.name ?? "Niente in riproduzione")
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(player.current?.artistNames ?? player.current?.albumArtistName ?? "")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tint(.primary)
                .disabled(player.current == nil)
                .accessibilityHint("Apre il menu del brano")
                if let track = player.current {
                    let liked = player.currentLiked
                    Button {
                        Task { await model.toggleFavorite(track) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.title2)
                            .foregroundStyle(liked ? Color.accentColor : .primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(liked ? "Non mi piace più" : "Mi piace")
                }
            }

            VStack(spacing: 6) {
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

            HStack(spacing: 44) {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.largeTitle)
                }
                .accessibilityLabel("Precedente")
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 44))
                        .frame(width: 64, height: 64)
                }
                .accessibilityLabel(player.isPlaying ? "Pausa" : "Riproduci")
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.largeTitle)
                }
                .disabled(!player.hasNext)
                .accessibilityLabel("Successivo")
            }
            .buttonStyle(.plain)
            .disabled(player.current == nil)

            Spacer(minLength: 12)

            // AirPlay in the middle with the source above it; the queue on the right.
            ZStack {
                VStack(spacing: 2) {
                    Label(player.isLocal ? "Sul dispositivo" : "Streaming",
                          systemImage: player.isLocal ? "arrow.down.circle.fill" : "dot.radiowaves.left.and.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    AirPlayButton()
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("AirPlay")
                }
                HStack {
                    Spacer()
                    Button {
                        showsQueue = true
                    } label: {
                        Image(systemName: "list.bullet").font(.title3).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("In coda")
                }
            }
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
        .sheet(isPresented: $showsQueue) {
            QueueView().presentationDetents([.medium, .large])
        }
    }
}

struct QueueView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        NavigationStack {
            List {
                if let current = player.current {
                    Section("In riproduzione") {
                        TrackRow(track: current, queue: player.queue, showsCover: true, swipes: false) {}
                    }
                }
                Section("Prossimi brani") {
                    ForEach(Array(player.playQueue.upcoming.enumerated()), id: \.offset) { offset, track in
                        TrackRow(track: track, queue: player.queue, showsCover: true, swipes: false) {
                            player.jump(to: player.index + 1 + offset)
                        }
                    }
                    .onDelete { offsets in
                        for offset in offsets.sorted(by: >) { player.removeFromQueue(at: player.index + 1 + offset) }
                    }
                    .onMove { source, destination in player.moveUpcoming(from: source, to: destination) }
                }
            }
            .listStyle(.plain)
            .navigationTitle("In coda")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
