import Foundation

extension JellyfinClient {
    static let itemFields = "SortName,DateCreated,ProductionYear,AlbumArtist,AlbumArtists,ArtistItems,MediaSources"

    /// One page of the music library. Artists come from `/Artists/AlbumArtists`, so only artists
    /// with albums show up; albums and tracks from `/Items`.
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
        ]
        if let minDateLastSaved {
            query.append(URLQueryItem(name: "MinDateLastSaved", value: JellyfinDate.format(minDateLastSaved)))
        }
        if kind == .artist {
            return try await get("Artists/AlbumArtists", query: query)
        }
        query.append(URLQueryItem(name: "IncludeItemTypes", value: kind.rawValue))
        query.append(URLQueryItem(name: "Recursive", value: "true"))
        return try await get("Items", query: query)
    }
}
