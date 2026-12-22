import SwiftUI
import JadeCore
import JadeServerKit

/// A mix as Home shows it: from Jade-Server (`/mixes`), from its older suggestions, or made on the device.
struct HomeMix: Identifiable, Hashable {
    enum Source: Hashable {
        /// A mix of `/mixes`: its songs are fetched when it opens.
        case server
        /// Made from `/suggestions/for-you` or `/rediscover` (servers without mixes): songs already here.
        case suggestions
        /// Made on the device (`localMixes`): songs already here.
        case local
    }

    let id: String
    let kind: String
    let title: String
    let subtitle: String
    let description: String
    let mood: String?
    let source: Source
    /// Albums for the covers on the card, at most 3.
    let coverAlbumIds: [String]
    var songs: [MixSong]
    let trackCount: Int

    /// Whether the songs came from Jade-Server, so "Non mi interessa" makes sense.
    var canHide: Bool { source != .local }
    /// "Altri brani": Jade-Server can make these again with other songs.
    var canRefresh: Bool { source == .server && ["today", "taste", "weekly", "custom"].contains(kind) }
    /// Sent with the plays, so Jade-Server learns what gets skipped in its own mixes.
    var playContext: String? { source == .server ? "mix:\(id)" : nil }
    /// Mixes made with "Crea un mix" can be deleted.
    var canDelete: Bool { source == .server && kind == "custom" }
}

struct MixSong: Identifiable, Hashable {
    let track: TrackRecord
    let reason: String?
    var id: String { track.id }
}

/// Colours of the mix cards: from the mood when the server gives one, otherwise from the kind.
/// All dark enough for white text (at least 4.5:1).
enum MixColors {
    static func color(for mix: HomeMix) -> Color {
        if let mood = mix.mood, let color = byMood[mood] { return color }
        return byKind[mix.kind] ?? Artwork.color(for: mix.id)
    }

    static let byMood: [String: Color] = [
        "chill": Color(red: 0.17, green: 0.23, blue: 0.56),
        "energy": Color(red: 0.76, green: 0.25, blue: 0.05),
        "focus": Color(red: 0.04, green: 0.45, blue: 0.52),
        "melancholy": Color(red: 0.37, green: 0.24, blue: 0.77),
        "party": Color(red: 0.65, green: 0.12, blue: 0.30),
    ]

    static let byKind: [String: Color] = [
        "daily": Color(red: 0.17, green: 0.23, blue: 0.56),
        "today": Color(red: 0.17, green: 0.23, blue: 0.56),
        "taste": Color(red: 0.04, green: 0.45, blue: 0.52),
        "on-repeat": Color(red: 0.76, green: 0.25, blue: 0.05),
        "custom": Color(red: 0.37, green: 0.24, blue: 0.77),
        "time-of-day": Color(red: 0.17, green: 0.23, blue: 0.56),
        "genre-top": Color(red: 0.76, green: 0.25, blue: 0.05),
        "top": Color(red: 0.76, green: 0.25, blue: 0.05),
        "rediscover": Color(red: 0.17, green: 0.48, blue: 0.24),
        "weekly": Color(red: 0.65, green: 0.12, blue: 0.30),
        "liked": Color(red: 0.37, green: 0.24, blue: 0.77),
        "mood": Color(red: 0.04, green: 0.45, blue: 0.52),
    ]
}

extension AppModel {
    /// Home's mixes, today's first. Jade-Server's when it has them; otherwise made from its suggestions
    /// and the library; without the server, made on the device. `learning`: the server doesn't know you yet.
    func loadHomeMixes() async -> (mixes: [HomeMix], learning: Bool) {
        guard !isOffline else { return ([], false) }
        if jadeServer.isConnected {
            if let summaries = try? await jadeServer.mixes() {
                let ready = summaries.filter(\.isReady)
                let featured = ready.firstIndex { $0.featured == true } ?? 0
                var ordered = ready
                if featured > 0 { ordered.insert(ordered.remove(at: featured), at: 0) }
                let learning = summaries.contains { $0.status == "learning" }
                if !ordered.isEmpty { return (ordered.map(homeMix(from:)), learning) }
                if learning { return (localHomeMixes(), true) }
            }
            return await mixesFromSuggestions()
        }
        return (localHomeMixes(), false)
    }

    /// Songs of a server mix, matched to the library (songs not synced yet are left out).
    func songs(ofMix id: String) async throws -> [MixSong] {
        let detail = try await jadeServer.mix(id: id)
        return mixSongs(from: detail.tracks)
    }

    func mixSongs(from suggested: [SuggestedTrack]) -> [MixSong] {
        let reasons = Dictionary(suggested.map { ($0.trackId, $0.because.text) }, uniquingKeysWith: { first, _ in first })
        let tracks = (try? database?.tracks(ids: suggested.map(\.trackId))) ?? []
        return tracks.map { MixSong(track: $0, reason: reasons[$0.id] ?? nil) }
    }

    private func homeMix(from summary: MixSummary) -> HomeMix {
        let covers = ((try? database?.tracks(ids: summary.coverTrackIds ?? [])) ?? []).compactMap(\.albumId)
        return HomeMix(id: summary.id, kind: summary.kind, title: summary.title, subtitle: summary.subtitle ?? "",
                       description: summary.description ?? "", mood: summary.mood, source: .server,
                       coverAlbumIds: Array(uniqued(covers).prefix(3)), songs: [], trackCount: summary.trackCount ?? 0)
    }

    private func homeMix(from local: LocalMix) -> HomeMix {
        let covers = uniqued(local.songs.compactMap(\.track.albumId))
        return HomeMix(id: local.id, kind: local.kind.rawValue, title: local.title, subtitle: local.subtitle,
                       description: local.description, mood: nil, source: .local, coverAlbumIds: Array(covers.prefix(3)),
                       songs: local.songs.map { MixSong(track: $0.track, reason: $0.reason) }, trackCount: local.songs.count)
    }

    private func localHomeMixes() -> [HomeMix] {
        ((try? database?.localMixes()) ?? []).map(homeMix(from:))
    }

    /// Servers without `/mixes`: "Per te" becomes today's mix and "Riscopri" a mix, with the device's own after them.
    private func mixesFromSuggestions() async -> (mixes: [HomeMix], learning: Bool) {
        var mixes: [HomeMix] = []
        var learning = false
        if let list = try? await jadeServer.forYou() {
            learning = list.isLearning
            let picked = mixSongs(from: list.tracks)
            if picked.count >= 5 {
                mixes.append(HomeMix(id: "server-for-you", kind: "daily", title: MixCalendar.title(for: Date()),
                                     subtitle: String(localized: "Il tuo mix di oggi"),
                                     description: String(localized: "Scelto da Jade-Server in base a quello che ascolti. Cambia ogni giorno."),
                                     mood: nil, source: .suggestions, coverAlbumIds: Array(uniqued(picked.compactMap(\.track.albumId)).prefix(3)),
                                     songs: picked, trackCount: picked.count))
            }
        }
        if let list = try? await jadeServer.rediscover() {
            let picked = mixSongs(from: list.tracks)
            if picked.count >= 5 {
                mixes.append(HomeMix(id: "server-rediscover", kind: "rediscover", title: String(localized: "Riscopri"),
                                     subtitle: String(localized: "Li amavi, non li senti da un po'"),
                                     description: String(localized: "Brani che hai ascoltato tanto e poi lasciato lì."),
                                     mood: nil, source: .suggestions, coverAlbumIds: Array(uniqued(picked.compactMap(\.track.albumId)).prefix(3)),
                                     songs: picked, trackCount: picked.count))
            }
        }
        let taken = Set(mixes.map(\.kind))
        let local = localHomeMixes().filter { !taken.contains($0.kind) && (mixes.isEmpty || $0.kind != "daily") }
        return (mixes + local, learning)
    }

    private func uniqued(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

/// Home's "Per te": today's mix big at the top, the others smaller under it.
struct MixesSection: View {
    @Environment(AppModel.self) private var model
    let mixes: [HomeMix]
    /// Loads the mixes again, so a new one shows up after "Crea un mix".
    var reload: () async -> Void = {}
    /// `-JadeDemoCreateMix` opens "Crea un mix" right away (screenshots).
    @State private var creating = AppModel.isDemo && ProcessInfo.processInfo.arguments.contains("-JadeDemoCreateMix")

    /// "Crea un mix" needs Jade-Server's mixes (1.6 or newer).
    private var canCreate: Bool { mixes.contains { $0.source == .server } }

    var body: some View {
        if let today = mixes.first {
            VStack(alignment: .leading, spacing: 22) {
                MixHeroCard(mix: today)
                    .padding(.horizontal)
                if mixes.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Altri mix per te")
                            .font(.title3.bold())
                            .padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(mixes.dropFirst()) { mix in
                                    NavigationLink(value: mix) { MixCard(mix: mix) }
                                        .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                if canCreate {
                    Button {
                        creating = true
                    } label: {
                        Label("Crea un mix dal tuo umore", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                .foregroundStyle(.secondary))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal)
                }
            }
            .sheet(isPresented: $creating, onDismiss: { Task { await reload() } }) { CreateMixSheet() }
        }
    }
}

/// Three covers fanned out, slightly turned, as on the mix cards.
private struct CoverFan: View {
    let albumIds: [String]
    let size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.09) {
            ForEach(albumIds, id: \.self) { id in
                Artwork(itemId: id, tag: nil, cornerRadius: size * 0.1, pixelSize: 240)
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
            }
        }
        .rotationEffect(.degrees(-8))
        .accessibilityHidden(true)
    }
}

private struct MixTitle: View {
    let text: String
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .heavy))
            .fontWidth(.expanded)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.leading)
            .foregroundStyle(.white)
    }
}

/// Today's mix: the whole width, its title and why it exists, and a play button.
struct MixHeroCard: View {
    @Environment(AppModel.self) private var model
    let mix: HomeMix
    @State private var starting = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: mix) {
                ZStack(alignment: .topTrailing) {
                    MixColors.color(for: mix)
                    CoverFan(albumIds: mix.coverAlbumIds, size: 64)
                        .offset(x: 14, y: 22)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("IL TUO MIX DI OGGI")
                            .font(.caption.weight(.bold))
                            .tracking(1)
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 0)
                        MixTitle(text: mix.title, size: 30)
                            // Longer titles run above the play button: keep them clear of it.
                            .padding(.bottom, 6)
                        Text(mix.description.isEmpty ? mix.subtitle : mix.description)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                            .padding(.trailing, 70)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                .frame(height: 230)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(mix.title), il tuo mix di oggi")
            .accessibilityHint(mix.description)

            Button {
                Task { await play() }
            } label: {
                Group {
                    if starting { ProgressView().tint(.black) } else { Image(systemName: "play.fill").font(.title3) }
                }
                .foregroundStyle(.black)
                .frame(width: 52, height: 52)
                .background(Color.jade, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityLabel("Riproduci \(mix.title)")
        }
    }

    private func play() async {
        guard !starting else { return }
        starting = true
        defer { starting = false }
        var songs = mix.songs
        if songs.isEmpty, mix.source == .server { songs = (try? await model.songs(ofMix: mix.id)) ?? [] }
        guard !songs.isEmpty else { return }
        model.play(songs.map(\.track), context: mix.playContext)
    }
}

/// One of the other mixes: a square card with its title, the subtitle under it.
struct MixCard: View {
    let mix: HomeMix

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                MixColors.color(for: mix)
                CoverFan(albumIds: Array(mix.coverAlbumIds.prefix(2)), size: 46)
                    .offset(x: 46, y: -64)
                MixTitle(text: mix.title, size: 17)
                    .padding(10)
            }
            .frame(width: 140, height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(mix.subtitle)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 140, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// An open mix: its colour and covers, why it exists, then the songs, each with the reason it was picked.
struct MixDetailView: View {
    @Environment(AppModel.self) private var model
    let mix: HomeMix
    @State private var songs: [MixSong]
    @State private var failed = false
    @State private var refreshing = false
    @Environment(\.dismiss) private var dismiss

    init(mix: HomeMix) {
        self.mix = mix
        _songs = State(initialValue: mix.songs)
    }

    private var tracks: [TrackRecord] { songs.map(\.track) }

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .topTrailing) {
                    MixColors.color(for: mix)
                    CoverFan(albumIds: mix.coverAlbumIds, size: 84)
                        .offset(x: 20, y: 30)
                    MixTitle(text: mix.title, size: 34)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(mix.title)
                .accessibilityAddTraits(.isHeader)
                if !mix.description.isEmpty {
                    Text(mix.description).font(.subheadline)
                }
                Text(meta).font(.footnote).foregroundStyle(.secondary)
                PlayButtons(tracks: tracks, context: mix.playContext)
                    .disabled(tracks.isEmpty)
            }
            .listRowSeparator(.hidden)
            .padding(.bottom, 8)

            if songs.isEmpty {
                Group {
                    if failed {
                        ContentUnavailableView("Mix non disponibile", systemImage: "wifi.exclamationmark",
                                               description: Text("Jade-Server non risponde. Riprova tra poco."))
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .listRowSeparator(.hidden)
            }
            ForEach(songs) { song in
                TrackRow(track: song.track, queue: tracks, showsCover: true,
                         onTap: { model.play(tracks, startAt: tracks.firstIndex(of: song.track) ?? 0, context: mix.playContext) },
                         note: song.reason,
                         onHide: mix.canHide && model.jadeServer.isConnected ? { whole in hide(song, wholeArtist: whole) } : nil)
            }
            if mix.canRefresh && !songs.isEmpty {
                Button {
                    Task { await refresh() }
                } label: {
                    HStack {
                        if refreshing { ProgressView() }
                        Text("Altri brani così").font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.quaternary))
                }
                .buttonStyle(.plain)
                .disabled(refreshing)
                .listRowSeparator(.hidden)
                .padding(.top, 8)
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { DownloadButton(tracks: tracks) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") { model.playNext(tracks) }
                    Button("Aggiungi in coda", systemImage: "text.line.last.and.arrowtriangle.forward") { model.addToQueue(tracks) }
                    if mix.canDelete {
                        Button("Elimina mix", systemImage: "trash", role: .destructive) {
                            Task {
                                try? await model.jadeServer.deleteMix(id: mix.id)
                                dismiss()
                            }
                        }
                    }
                } label: {
                    Label("Altro", systemImage: "ellipsis")
                }
                .disabled(tracks.isEmpty && !mix.canDelete)
            }
        }
        .task(id: mix.id) {
            guard songs.isEmpty, mix.source == .server else { return }
            do {
                songs = try await model.songs(ofMix: mix.id)
            } catch {
                failed = true
            }
        }
    }

    private var meta: String {
        let count = songs.isEmpty ? mix.trackCount : songs.count
        var parts = [count == 1 ? String(localized: "1 brano") : String(localized: "\(count) brani")]
        if !songs.isEmpty { parts.append(Format.totalMinutes(tracks)) }
        if mix.source == .local { parts.append(String(localized: "Fatto da Jade sul telefono")) }
        return parts.joined(separator: " · ")
    }

    private func refresh() async {
        refreshing = true
        defer { refreshing = false }
        if let detail = try? await model.jadeServer.refreshMix(id: mix.id) {
            let fresh = model.mixSongs(from: detail.tracks)
            if !fresh.isEmpty { songs = fresh }
        }
    }

    /// "Non mi interessa": the song (or every song of its artist) leaves the mix at once.
    private func hide(_ song: MixSong, wholeArtist: Bool) {
        let track = song.track
        let artist = track.albumArtistName ?? track.artistNames ?? ""
        if wholeArtist {
            songs.removeAll { ($0.track.albumArtistName ?? $0.track.artistNames ?? "") == artist }
        } else {
            songs.removeAll { $0.id == track.id }
        }
        Task {
            if wholeArtist {
                try? await model.jadeServer.hide(kind: "artist", key: artist, label: artist)
            } else {
                try? await model.jadeServer.hide(kind: "track", key: track.id, label: "\(track.name) · \(artist)")
            }
        }
    }
}

/// "Crea un mix": how you feel, where to start from, how long. Jade-Server makes it (kept 7 days) and it starts playing.
struct CreateMixSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var options: MixOptions?
    @State private var mood: String?
    @State private var start: Start = .library
    @State private var genre: String?
    @State private var minutes = 60
    @State private var working = false
    @State private var problem: String?

    enum Start: Hashable { case library, genre, top }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let options {
                        group(String(localized: "Come ti senti?")) {
                            ForEach(options.moods, id: \.key) { item in
                                chip(item.name, selected: mood == item.key) { mood = mood == item.key ? nil : item.key }
                            }
                        }
                        group(String(localized: "Da dove parto?")) {
                            chip(String(localized: "Tutta la libreria"), selected: start == .library) { start = .library }
                            if !options.genres.isEmpty {
                                chip(String(localized: "Un genere"), selected: start == .genre) {
                                    start = .genre
                                    if genre == nil { genre = options.genres.first?.key }
                                }
                            }
                            chip(String(localized: "I miei più ascoltati"), selected: start == .top) { start = .top }
                        }
                        if start == .genre {
                            group(String(localized: "Quale genere?")) {
                                ForEach(options.genres, id: \.key) { item in
                                    chip(item.name, selected: genre == item.key) { genre = item.key }
                                }
                            }
                        }
                        group(String(localized: "Quanto dura?")) {
                            ForEach(options.minutes, id: \.self) { value in
                                chip(Self.length(value), selected: minutes == value) { minutes = value }
                            }
                        }
                        if let problem {
                            Text(problem).font(.subheadline).foregroundStyle(.red)
                        }
                        Button {
                            Task { await create() }
                        } label: {
                            HStack {
                                if working { ProgressView().tint(.black) }
                                Text("Crea e ascolta").font(.headline)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .foregroundStyle(.black)
                        .disabled(working)
                        Text("Il mix resta in Home per una settimana.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    } else if let problem {
                        ContentUnavailableView("Non riesco a creare mix", systemImage: "wifi.exclamationmark", description: Text(problem))
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                    }
                }
                .padding()
            }
            .navigationTitle("Crea un mix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .task {
            do {
                let loaded = try await model.jadeServer.mixOptions()
                options = loaded
                if loaded.minutes.contains(60) { minutes = 60 } else if let first = loaded.minutes.first { minutes = first }
            } catch {
                problem = String(localized: "Jade-Server non risponde, o è una versione che non sa ancora creare mix.")
            }
        }
    }

    private static func length(_ minutes: Int) -> String {
        if minutes < 60 { return String(localized: "\(minutes) min") }
        if minutes == 60 { return String(localized: "1 ora") }
        if minutes % 60 == 0 { return String(localized: "\(minutes / 60) ore") }
        return String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { content() }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Color.black : Color.primary)
                .background(selected ? Color.jade : Color.clear, in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.secondary.opacity(0.4)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func create() async {
        working = true
        problem = nil
        defer { working = false }
        let seed: MixSeed? = switch start {
        case .library: nil
        case .genre: genre.map { MixSeed.genre($0) }
        case .top: .top
        }
        do {
            let detail = try await model.jadeServer.createMix(mood: mood, seed: seed, minutes: minutes)
            let songs = model.mixSongs(from: detail.tracks)
            guard !songs.isEmpty else {
                problem = String(localized: "Il mix è vuoto: i brani non sono ancora nella libreria del telefono. Aggiorna la libreria e riprova.")
                return
            }
            model.play(songs.map(\.track), context: "mix:\(detail.mix.id)")
            dismiss()
        } catch JadeServerError.api(let code, let message) {
            switch code {
            case "learning": problem = String(localized: "Jade-Server non conosce ancora abbastanza i tuoi ascolti. Ascolta un po' di musica e riprova.")
            case "nothing_found": problem = String(localized: "Non ho trovato brani adatti. Prova un altro umore o un altro genere.")
            default: problem = message
            }
        } catch {
            problem = String(localized: "Jade-Server non risponde. Riprova tra poco.")
        }
    }
}
