import Foundation

extension JellyfinClient {
    static let itemFields = "SortName,DateCreated,ProductionYear,AlbumArtist,AlbumArtists,ArtistItems,Container"

    /// One page of the music library. Artists come from `/Artists/AlbumArtists`, so only artists
    /// with albums show up; albums and tracks from `/Items`.
    /// Item pages can be large on big libraries, so they get more time than other calls.
    static let itemPageTimeout: TimeInterval = 60

    public func items(userId: String, kind: ItemKind, startIndex: Int, limit: Int, minDateLastSaved: Date?) async throws -> ItemsPage {
        var query = [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "StartIndex", value: String(startIndex)),
            URLQueryItem(name: "Limit", value: String(limit)),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "SortOrder", value: "Ascending"),
            URLQueryItem(name: "Fields", value: Self.itemFields),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
            URLQueryItem(name: "EnableTotalRecordCount", value: "true"),
            URLQueryItem(name: "EnableUserData", value: "true"),
        ]
        if let minDateLastSaved {
            // Not `MinDateLastSaved`: Jellyfin 10.9 and 10.10 answer 500 to it (its SQL parameter is bound
            // under the wrong name). This one filters on the same date, in those versions and in 10.11.
            query.append(URLQueryItem(name: "MinDateLastSavedForUser", value: JellyfinDate.format(minDateLastSaved)))
        }
        if kind == .artist {
            return try await get("Artists/AlbumArtists", query: query, timeout: Self.itemPageTimeout)
        }
        query.append(URLQueryItem(name: "IncludeItemTypes", value: kind.rawValue))
        query.append(URLQueryItem(name: "Recursive", value: "true"))
        return try await get("Items", query: query, timeout: Self.itemPageTimeout)
    }
}

extension JellyfinClient {
    /// Marks or unmarks an item as a favourite ("Brani piaciuti") for `userId`.
    public func setFavorite(userId: String, itemId: String, isFavorite: Bool) async throws {
        _ = try await send(request(isFavorite ? "POST" : "DELETE", "UserFavoriteItems/\(itemId)",
                                   query: [URLQueryItem(name: "userId", value: userId)]))
    }
}

extension JellyfinClient {
    /// Jellyfin's own "Instant Mix" from a song, album or artist (songs of the same genres).
    /// The radio used when Jade-Server is not there.
    public func instantMix(userId: String, itemId: String, limit: Int = 100) async throws -> ItemsPage {
        try await get("Items/\(itemId)/InstantMix", query: [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "Limit", value: String(limit)),
            URLQueryItem(name: "EnableImages", value: "false"),
        ])
    }

    /// Tells Jellyfin that `userId` listened to an item at `date`: its play count goes up by one and
    /// "last played" moves to `date`. Used for plays made in Jade, also those made offline and sent later.
    public func markPlayed(userId: String, itemId: String, at date: Date) async throws {
        _ = try await send(request("POST", "UserPlayedItems/\(itemId)", query: [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "datePlayed", value: JellyfinDate.format(date)),
        ]))
    }
}

extension JellyfinClient {
    /// The user's audio playlists (Jellyfin returns them all at once: there are never many).
    public func playlists(userId: String) async throws -> ItemsPage {
        try await get("Items", query: [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "IncludeItemTypes", value: "Playlist"),
            URLQueryItem(name: "MediaTypes", value: "Audio"),
            URLQueryItem(name: "Recursive", value: "true"),
            URLQueryItem(name: "SortBy", value: "SortName"),
            URLQueryItem(name: "Fields", value: "SortName,DateCreated,ChildCount"),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
        ], timeout: Self.itemPageTimeout)
    }

    /// One page of a playlist, in playlist order.
    public func playlistItems(userId: String, playlistId: String, startIndex: Int, limit: Int) async throws -> ItemsPage {
        try await get("Playlists/\(playlistId)/Items", query: [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "StartIndex", value: String(startIndex)),
            URLQueryItem(name: "Limit", value: String(limit)),
            URLQueryItem(name: "Fields", value: Self.itemFields),
            URLQueryItem(name: "EnableImageTypes", value: "Primary"),
            URLQueryItem(name: "EnableTotalRecordCount", value: "true"),
            URLQueryItem(name: "EnableUserData", value: "true"),
        ], timeout: Self.itemPageTimeout)
    }
}

/// URLs the player and image views load directly (AVPlayer and AsyncImage can't add headers, so the token goes in the query).
public enum JellyfinURLs {
    public static func audioStream(session: JellyfinSession, deviceId: String, itemId: String) -> URL {
        build(session, "Audio/\(itemId)/universal", [
            ("UserId", session.userId),
            ("DeviceId", deviceId),
            ("api_key", session.accessToken),
            ("Container", "flac,mp3,m4a,aac,alac,opus,ogg,wav"),
            ("TranscodingContainer", "mp4"),
            ("TranscodingProtocol", "hls"),
            ("AudioCodec", "aac"),
            ("MaxStreamingBitrate", "140000000"),
        ])
    }

    /// The original file, streamed as it is, with byte ranges ("Ascolta insieme" sends it on to guests).
    public static func staticAudio(session: JellyfinSession, itemId: String) -> URL {
        build(session, "Audio/\(itemId)/stream", [("static", "true"), ("api_key", session.accessToken)])
    }

    /// The original file, as stored on the server: what Jade keeps for offline listening.
    public static func download(session: JellyfinSession, itemId: String) -> URL {
        build(session, "Items/\(itemId)/Download", [("api_key", session.accessToken)])
    }

    public static func userImage(session: JellyfinSession, maxWidth: Int) -> URL {
        build(session, "Users/\(session.userId)/Images/Primary", [("maxWidth", String(maxWidth)), ("quality", "90")])
    }

    public static func image(session: JellyfinSession, itemId: String, tag: String?, maxWidth: Int) -> URL {
        var query = [("maxWidth", String(maxWidth)), ("quality", "90")]
        if let tag { query.insert(("tag", tag), at: 0) }
        return build(session, "Items/\(itemId)/Images/Primary", query)
    }

    static func build(_ session: JellyfinSession, _ path: String, _ query: [(String, String)]) -> URL {
        var components = URLComponents(url: session.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components.url!
    }
}
