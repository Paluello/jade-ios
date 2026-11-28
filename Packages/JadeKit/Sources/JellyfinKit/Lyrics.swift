import Foundation

/// A song's lyrics. Synced lyrics carry the second each line starts.
public struct Lyrics: Sendable, Equatable, Codable {
    public struct Line: Sendable, Equatable, Hashable, Codable {
        public let text: String
        public let start: Double?
        public init(text: String, start: Double?) { self.text = text; self.start = start }
    }

    public let lines: [Line]
    public let isSynced: Bool

    public init(lines: [Line], isSynced: Bool) { self.lines = lines; self.isSynced = isSynced }

    /// Index of the line being sung at `seconds`, or nil before the first line or for unsynced lyrics.
    public func activeLine(at seconds: Double) -> Int? {
        guard isSynced else { return nil }
        var result: Int?
        for (index, line) in lines.enumerated() {
            guard let start = line.start else { continue }
            if start <= seconds { result = index } else { break }
        }
        return result
    }
}

struct LyricDTO: Decodable {
    struct Metadata: Decodable {
        let isSynced: Bool?
        enum CodingKeys: String, CodingKey { case isSynced = "IsSynced" }
    }
    struct Line: Decodable {
        let text: String?
        let start: Int64?
        enum CodingKeys: String, CodingKey { case text = "Text", start = "Start" }
    }
    let metadata: Metadata?
    let lyrics: [Line]?
    enum CodingKeys: String, CodingKey { case metadata = "Metadata", lyrics = "Lyrics" }
}

extension JellyfinClient {
    /// Lyrics stored on the server (Jellyfin 10.9+), or nil when the song has none.
    public func lyrics(itemId: String) async throws -> Lyrics? {
        let dto: LyricDTO
        do {
            dto = try await get("Audio/\(itemId)/Lyrics")
        } catch JellyfinError.http(404) {
            return nil
        }
        let lines = (dto.lyrics ?? []).map { Lyrics.Line(text: $0.text ?? "", start: $0.start.map { Double($0) / 10_000_000 }) }
        guard !lines.isEmpty else { return nil }
        let synced = (dto.metadata?.isSynced ?? false) || lines.contains { $0.start != nil && $0.start! > 0 }
        return Lyrics(lines: lines, isSynced: synced)
    }
}
