import SwiftUI
import JadeCore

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
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.current?.name ?? "Niente in riproduzione")
                        .font(.title2.bold())
                        .lineLimit(1)
                    Text(player.current?.artistNames ?? player.current?.albumArtistName ?? "")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let track = player.current {
                    let liked = player.currentLiked
                    Button {
                        Task { await model.toggleFavorite(track) }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.title2)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.glass)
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

            HStack {
                Label("Streaming", systemImage: "dot.radiowaves.left.and.right")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
                ForEach(Array(player.queue.enumerated()), id: \.offset) { offset, track in
                    if offset >= player.index {
                        TrackRow(track: track, queue: player.queue, showsCover: true)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("In coda")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
