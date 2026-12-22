import AppIntents
import JadeCore

// Siri and Comandi Rapidi. Everything reads the local library, so it works offline too
// (offline, only songs on the device play). The phrases need "Jade" in them: Apple requires
// the app's name in App Shortcuts phrases. The phrases below are Italian; AppShortcuts.xcstrings has the English ones.

// MARK: - Shared

enum JadeVoiceError: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case notFound
    case nothingPlayable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Apri Jade e accedi al tuo server Jellyfin."
        case .notFound: "Non lo trovo nella tua libreria."
        case .nothingPlayable: "Senza rete posso mettere solo i brani scaricati, e qui non ce ne sono."
        }
    }
}

@MainActor
enum JadeVoice {
    /// The local library, starting Jade first if Siri woke it up.
    static func database() async throws -> AppDatabase {
        let model = AppModel.shared
        await model.ensureStarted()
        guard let database = model.database else { throw JadeVoiceError.signedOut }
        return database
    }

    static func play(_ tracks: [TrackRecord], startAt index: Int = 0, shuffled: Bool = false) throws {
        let model = AppModel.shared
        guard !tracks.isEmpty else { throw JadeVoiceError.notFound }
        guard tracks.contains(where: model.isPlayable) else { throw JadeVoiceError.nothingPlayable }
        model.play(tracks, startAt: index, shuffled: shuffled)
    }

    /// A song plays inside its album, as when it is tapped in the app.
    static func play(track: TrackRecord, in database: AppDatabase) throws {
        let album = track.albumId.flatMap { try? database.tracks(ofAlbum: $0) }
        guard let album, let index = album.firstIndex(where: { $0.id == track.id }) else { return try play([track]) }
        try play(album, startAt: index)
    }
}

// MARK: - Library items Siri can name

struct AlbumEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { TypeDisplayRepresentation(name: LocalizedStringResource("siri.album", defaultValue: "Album")) }
    static var defaultQuery: AlbumQuery { AlbumQuery() }

    let id: String
    let name: String
    let artist: String?

    init(_ album: AlbumRecord) {
        id = album.id; name = album.name; artist = album.albumArtistName
    }

    var displayRepresentation: DisplayRepresentation {
        if let artist { DisplayRepresentation(title: "\(name)", subtitle: "\(artist)") } else { DisplayRepresentation(title: "\(name)") }
    }
}

struct AlbumQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [AlbumEntity] {
        let database = try await JadeVoice.database()
        return identifiers.compactMap { try? database.album(id: $0) }.map(AlbumEntity.init)
    }

    func entities(matching string: String) async throws -> [AlbumEntity] {
        try await JadeVoice.database().search(string).albums.map(AlbumEntity.init)
    }

    /// The names Siri recognizes straight from the phrase: most played albums, then the newest.
    func suggestedEntities() async throws -> [AlbumEntity] {
        try await JadeVoice.database().voiceAlbums(limit: 150).map(AlbumEntity.init)
    }
}

struct ArtistEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Artista" }
    static var defaultQuery: ArtistQuery { ArtistQuery() }

    let id: String
    let name: String

    init(_ artist: ArtistRecord) {
        id = artist.id; name = artist.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ArtistQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ArtistEntity] {
        let database = try await JadeVoice.database()
        return identifiers.compactMap { try? database.artist(id: $0) }.map(ArtistEntity.init)
    }

    func entities(matching string: String) async throws -> [ArtistEntity] {
        try await JadeVoice.database().search(string).artists.map(ArtistEntity.init)
    }

    func suggestedEntities() async throws -> [ArtistEntity] {
        try await JadeVoice.database().voiceArtists(limit: 100).map(ArtistEntity.init)
    }
}

struct PlaylistEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { TypeDisplayRepresentation(name: LocalizedStringResource("siri.playlist", defaultValue: "Playlist")) }
    static var defaultQuery: PlaylistQuery { PlaylistQuery() }

    let id: String
    let name: String

    init(_ playlist: PlaylistRecord) {
        id = playlist.id; name = playlist.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct PlaylistQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PlaylistEntity] {
        let database = try await JadeVoice.database()
        return identifiers.compactMap { try? database.playlist(id: $0) }.map(PlaylistEntity.init)
    }

    func entities(matching string: String) async throws -> [PlaylistEntity] {
        try await JadeVoice.database().search(string).playlists.map(PlaylistEntity.init)
    }

    func suggestedEntities() async throws -> [PlaylistEntity] {
        try await JadeVoice.database().playlists().map(PlaylistEntity.init)
    }
}

// MARK: - Actions

/// "Ehi Siri, cerca su Jade" → "Cosa vuoi ascoltare?" → any artist, album, playlist or song.
struct PlaySearchIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Ascolta su Jade" }
    static var description: IntentDescription { IntentDescription("Cerca nella tua libreria un artista, un album, una playlist o un brano e lo fa partire.") }

    @Parameter(title: "Cosa ascoltare", requestValueDialog: "Cosa vuoi ascoltare?")
    var query: String

    static var parameterSummary: some ParameterSummary { Summary("Ascolta \(\.$query)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let database = try await JadeVoice.database()
        guard let match = try database.voiceMatch(query) else { throw JadeVoiceError.notFound }
        switch match {
        case .artist(let artist):
            try JadeVoice.play(database.tracks(ofArtist: artist.id), shuffled: true)
            return .result(dialog: "Metto \(artist.name).")
        case .album(let album):
            try JadeVoice.play(database.tracks(ofAlbum: album.id))
            if let artist = album.albumArtistName { return .result(dialog: "Metto \(album.name) di \(artist).") }
            return .result(dialog: "Metto \(album.name).")
        case .playlist(let playlist):
            try JadeVoice.play(database.tracks(ofPlaylist: playlist.id))
            return .result(dialog: "Metto la playlist \(playlist.name).")
        case .track(let track):
            try JadeVoice.play(track: track, in: database)
            return .result(dialog: "Metto \(track.name).")
        }
    }
}

struct PlayAlbumIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Ascolta un album" }
    static var description: IntentDescription { IntentDescription("Fa partire un album della tua libreria, dal primo brano.") }

    @Parameter(title: LocalizedStringResource("siri.album", defaultValue: "Album"), requestValueDialog: "Quale album?")
    var album: AlbumEntity

    static var parameterSummary: some ParameterSummary { Summary("Ascolta \(\.$album)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let database = try await JadeVoice.database()
        try JadeVoice.play(database.tracks(ofAlbum: album.id))
        return .result()
    }
}

struct PlayArtistIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Ascolta un artista" }
    static var description: IntentDescription { IntentDescription("Mette in ordine casuale tutti i brani di un artista.") }

    @Parameter(title: "Artista", requestValueDialog: "Quale artista?")
    var artist: ArtistEntity

    static var parameterSummary: some ParameterSummary { Summary("Ascolta \(\.$artist)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let database = try await JadeVoice.database()
        try JadeVoice.play(database.tracks(ofArtist: artist.id), shuffled: true)
        return .result()
    }
}

struct PlayPlaylistIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Ascolta una playlist" }
    static var description: IntentDescription { IntentDescription("Fa partire una delle tue playlist di Jellyfin.") }

    @Parameter(title: LocalizedStringResource("siri.playlist", defaultValue: "Playlist"), requestValueDialog: "Quale playlist?")
    var playlist: PlaylistEntity

    static var parameterSummary: some ParameterSummary { Summary("Ascolta \(\.$playlist)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let database = try await JadeVoice.database()
        try JadeVoice.play(database.tracks(ofPlaylist: playlist.id))
        return .result()
    }
}

struct PlayLikedIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Ascolta i brani piaciuti" }
    static var description: IntentDescription { IntentDescription("Mette in ordine casuale i brani col cuore.") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let database = try await JadeVoice.database()
        try JadeVoice.play(database.likedTracks(), shuffled: true)
        return .result()
    }
}

struct ShuffleLibraryIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Casuale da tutta la libreria" }
    static var description: IntentDescription { IntentDescription("Mette brani a caso da tutta la tua libreria.") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let database = try await JadeVoice.database()
        // A random sample, as the "Casuale" tile in Home: huge libraries start at once.
        try JadeVoice.play(database.randomTracks(limit: 200))
        return .result()
    }
}

// MARK: - Phrases

/// What Siri understands without setting anything up. Every phrase must contain the app's name.
/// No "metti", "ascolta", "riproduci": Siri takes those as its own music requests and answers that
/// Jade doesn't support them (that path needs the paid Siri capability). Tested on iOS 26.
struct JadeShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .yellow }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayAlbumIntent(), phrases: [
            "Album \(\.$album) su \(.applicationName)",
            "\(.applicationName) album \(\.$album)",
            "Un album su \(.applicationName)",
        ], shortTitle: LocalizedStringResource("siri.album", defaultValue: "Album"), systemImageName: "square.stack")
        AppShortcut(intent: PlayArtistIntent(), phrases: [
            "Artista \(\.$artist) su \(.applicationName)",
            "\(.applicationName) artista \(\.$artist)",
            "Un artista su \(.applicationName)",
        ], shortTitle: "Artista", systemImageName: "music.mic")
        AppShortcut(intent: PlayPlaylistIntent(), phrases: [
            "Playlist \(\.$playlist) su \(.applicationName)",
            "\(.applicationName) playlist \(\.$playlist)",
            "Una playlist su \(.applicationName)",
        ], shortTitle: LocalizedStringResource("siri.playlist", defaultValue: "Playlist"), systemImageName: "music.note.list")
        AppShortcut(intent: PlayLikedIntent(), phrases: [
            "Brani piaciuti su \(.applicationName)",
            "Preferiti su \(.applicationName)",
            "\(.applicationName) brani piaciuti",
        ], shortTitle: "Brani piaciuti", systemImageName: "heart.fill")
        AppShortcut(intent: ShuffleLibraryIntent(), phrases: [
            "Casuale su \(.applicationName)",
            "Musica a caso su \(.applicationName)",
            "\(.applicationName) casuale",
        ], shortTitle: "Casuale", systemImageName: "shuffle")
        AppShortcut(intent: PlaySearchIntent(), phrases: [
            "Cerca su \(.applicationName)",
            "Cerca musica su \(.applicationName)",
            "Chiedi a \(.applicationName)",
        ], shortTitle: "Cerca e ascolta", systemImageName: "magnifyingglass")
    }
}
