import Foundation

public enum ItemKind: String, Sendable, CaseIterable {
    case artist = "MusicArtist"
    case album = "MusicAlbum"
    case track = "Audio"
}

public struct NameIdPair: Codable, Sendable, Equatable {
    public let id: String
    public let name: String?
    public init(id: String, name: String?) { self.id = id; self.name = name }
    enum CodingKeys: String, CodingKey { case id = "Id", name = "Name" }
}

/// Per-user state Jellyfin attaches to an item.
public struct UserItemData: Codable, Sendable, Equatable {
    public let isFavorite: Bool?
    /// How many times this user played it, on any client.
    public let playCount: Int?
    public init(isFavorite: Bool?, playCount: Int? = nil) { self.isFavorite = isFavorite; self.playCount = playCount }
    enum CodingKeys: String, CodingKey { case isFavorite = "IsFavorite", playCount = "PlayCount" }
}

/// The subset of Jellyfin's `BaseItemDto` that Jade stores.
public struct BaseItemDTO: Codable, Sendable, Equatable {
    public let id: String
    public let name: String?
    public let sortName: String?
    public let albumArtist: String?
    public let albumArtists: [NameIdPair]?
    public let artistItems: [NameIdPair]?
    public let albumId: String?
    public let indexNumber: Int?
    public let parentIndexNumber: Int?
    public let runTimeTicks: Int64?
    public let productionYear: Int?
    public let dateCreated: Date?
    public let container: String?
    public let imageTags: [String: String]?
    public let userData: UserItemData?
    /// "Audio", "Playlist", "Video"…
    public let type: String?
    /// Number of entries (playlists).
    public let childCount: Int?
    /// Whether the song has lyrics on the server (Jellyfin 10.9+). Nil when the server doesn't say.
    public let hasLyrics: Bool?

    public var isFavorite: Bool { userData?.isFavorite ?? false }

    public init(id: String, name: String?, sortName: String? = nil, albumArtist: String? = nil, albumArtists: [NameIdPair]? = nil,
                artistItems: [NameIdPair]? = nil, albumId: String? = nil, indexNumber: Int? = nil, parentIndexNumber: Int? = nil,
                runTimeTicks: Int64? = nil, productionYear: Int? = nil, dateCreated: Date? = nil, container: String? = nil,
                imageTags: [String: String]? = nil, userData: UserItemData? = nil, type: String? = nil, childCount: Int? = nil,
                hasLyrics: Bool? = nil) {
        self.id = id; self.name = name; self.sortName = sortName; self.albumArtist = albumArtist; self.albumArtists = albumArtists
        self.artistItems = artistItems; self.albumId = albumId; self.indexNumber = indexNumber
        self.parentIndexNumber = parentIndexNumber; self.runTimeTicks = runTimeTicks; self.productionYear = productionYear
        self.dateCreated = dateCreated; self.container = container; self.imageTags = imageTags
        self.userData = userData
        self.type = type; self.childCount = childCount; self.hasLyrics = hasLyrics
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", sortName = "SortName", albumArtist = "AlbumArtist", albumArtists = "AlbumArtists"
        case artistItems = "ArtistItems", albumId = "AlbumId", indexNumber = "IndexNumber"
        case parentIndexNumber = "ParentIndexNumber", runTimeTicks = "RunTimeTicks", productionYear = "ProductionYear"
        case dateCreated = "DateCreated", container = "Container", imageTags = "ImageTags", userData = "UserData"
        case type = "Type", childCount = "ChildCount", hasLyrics = "HasLyrics"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        sortName = try c.decodeIfPresent(String.self, forKey: .sortName)
        albumArtist = try c.decodeIfPresent(String.self, forKey: .albumArtist)
        albumArtists = try c.decodeIfPresent([NameIdPair].self, forKey: .albumArtists)
        artistItems = try c.decodeIfPresent([NameIdPair].self, forKey: .artistItems)
        albumId = try c.decodeIfPresent(String.self, forKey: .albumId)
        indexNumber = try c.decodeIfPresent(Int.self, forKey: .indexNumber)
        parentIndexNumber = try c.decodeIfPresent(Int.self, forKey: .parentIndexNumber)
        runTimeTicks = try c.decodeIfPresent(Int64.self, forKey: .runTimeTicks)
        productionYear = try c.decodeIfPresent(Int.self, forKey: .productionYear)
        // One odd date must not fail a whole page of the library.
        dateCreated = (try? c.decodeIfPresent(String.self, forKey: .dateCreated)).flatMap { $0.flatMap(JellyfinDate.parse) }
        container = try c.decodeIfPresent(String.self, forKey: .container)
        imageTags = try c.decodeIfPresent([String: String].self, forKey: .imageTags)
        userData = try? c.decodeIfPresent(UserItemData.self, forKey: .userData)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        childCount = try? c.decodeIfPresent(Int.self, forKey: .childCount)
        hasLyrics = try? c.decodeIfPresent(Bool.self, forKey: .hasLyrics)
    }

    /// Jellyfin durations are in 100-nanosecond ticks.
    public static func seconds(fromTicks ticks: Int64?) -> Double? {
        ticks.map { Double($0) / 10_000_000 }
    }

    public var durationSeconds: Double? { Self.seconds(fromTicks: runTimeTicks) }
}

public struct ItemsPage: Decodable, Sendable {
    public let items: [BaseItemDTO]
    public let totalRecordCount: Int
    public let startIndex: Int

    public init(items: [BaseItemDTO], totalRecordCount: Int, startIndex: Int) {
        self.items = items; self.totalRecordCount = totalRecordCount; self.startIndex = startIndex
    }

    enum CodingKeys: String, CodingKey { case items = "Items", totalRecordCount = "TotalRecordCount", startIndex = "StartIndex" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = try c.decodeIfPresent([BaseItemDTO].self, forKey: .items) ?? []
        totalRecordCount = try c.decodeIfPresent(Int.self, forKey: .totalRecordCount) ?? items.count
        startIndex = try c.decodeIfPresent(Int.self, forKey: .startIndex) ?? 0
    }
}
