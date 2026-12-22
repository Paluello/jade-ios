import Foundation
import GRDB

/// A mix Jade makes by itself from the plays on the device and the library, for Home without Jade-Server
/// (or when the server is older than its mixes). Same for the whole day: it changes the next morning.
public struct LocalMix: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable {
        /// Today's mix: what you play at this time of day, with liked songs around it.
        case daily
        /// Your most played songs.
        case top
        /// Songs you played a lot and not lately.
        case rediscover
        /// Your liked songs, a different handful each day.
        case liked
    }

    public struct Song: Sendable, Hashable, Identifiable {
        public let track: TrackRecord
        /// One line under the song, in the app language.
        public let reason: String?
        public var id: String { track.id }
    }

    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let description: String
    public let songs: [Song]
    public var id: String { "local-\(kind.rawValue)" }
}

/// When a mix changes and what it is called: the part of the day sets the title of today's mix.
public enum MixCalendar {
    public enum DayPart: Sendable { case morning, afternoon, evening, night }

    public static func dayPart(hour: Int) -> DayPart {
        switch hour {
        case 5..<12: .morning
        case 12..<18: .afternoon
        case 18..<23: .evening
        default: .night
        }
    }

    static var weekdays: [String] { [String(localized: "Domenica"), String(localized: "Lunedì"), String(localized: "Martedì"), String(localized: "Mercoledì"), String(localized: "Giovedì"), String(localized: "Venerdì"), String(localized: "Sabato")] }

    /// "Lunedì sera", "Sabato mattina"… After midnight it is still the evening's day ("Venerdì notte").
    public static func title(for date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let day = hour < 5 ? calendar.date(byAdding: .day, value: -1, to: date) ?? date : date
        let weekday = weekdays[(calendar.component(.weekday, from: day) - 1) % 7]
        return switch dayPart(hour: hour) {
        case .morning: String(localized: "\(weekday) mattina")
        case .afternoon: String(localized: "\(weekday) pomeriggio")
        case .evening: String(localized: "\(weekday) sera")
        case .night: String(localized: "\(weekday) notte")
        }
    }

    /// The same number all day long (from 5 in the morning), different the next day: seeds the shuffles.
    public static func daySeed(for date: Date, calendar: Calendar = .current) -> UInt64 {
        let shifted = date.addingTimeInterval(-5 * 3600)
        let parts = calendar.dateComponents([.year, .month, .day], from: shifted)
        let year: Int = parts.year ?? 0
        let month: Int = parts.month ?? 0
        let day: Int = parts.day ?? 0
        return UInt64(year * 10_000 + month * 100 + day)
    }
}

/// A small random generator that gives the same sequence for the same seed (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension AppDatabase {
    /// Home's mixes made on the device. Mixes without enough songs are left out; the order is Home's.
    public func localMixes(now: Date = Date(), calendar: Calendar = .current, size: Int = 30) throws -> [LocalMix] {
        let seed = MixCalendar.daySeed(for: now, calendar: calendar)
        return try writer.read { db -> [LocalMix] in
            let since = now.addingTimeInterval(-90 * 86_400)
            let plays = try Row.fetchAll(db, sql: "SELECT trackId, playedAt FROM play WHERE counted AND playedAt >= ?", arguments: [since])
            var localCount: [String: Int] = [:]
            var atThisTime: [String: Int] = [:]
            var lastPlayed: [String: Date] = [:]
            let part = MixCalendar.dayPart(hour: calendar.component(.hour, from: now))
            for row in plays {
                let id: String = row["trackId"]
                let date: Date = row["playedAt"]
                localCount[id, default: 0] += 1
                if MixCalendar.dayPart(hour: calendar.component(.hour, from: date)) == part { atThisTime[id, default: 0] += 1 }
                lastPlayed[id] = max(lastPlayed[id] ?? date, date)
            }
            // Plays older than 90 days still say when a song was last heard, for Riscopri.
            for row in try Row.fetchAll(db, sql: "SELECT trackId, MAX(playedAt) AS last FROM play WHERE counted AND playedAt < ? GROUP BY trackId", arguments: [since]) {
                let id: String = row["trackId"]
                if lastPlayed[id] == nil { lastPlayed[id] = row["last"] }
            }

            func tracks(_ ids: [String]) throws -> [String: TrackRecord] {
                guard !ids.isEmpty else { return [:] }
                let found = try TrackRecord.filter(ids.contains(Column("id"))).fetchAll(db)
                return Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }

            var generator = SeededGenerator(seed: seed)
            var mixes: [LocalMix] = []

            // Most played: Jade's plays of the last 3 months weigh more than Jellyfin's all-time count.
            let popular = try TrackRecord.fetchAll(db, sql: "SELECT * FROM track WHERE playCount > 0 ORDER BY playCount DESC LIMIT 300")
            var known = Dictionary(popular.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for (id, track) in try tracks(Array(localCount.keys)) { known[id] = track }
            let score: (TrackRecord) -> Int = { $0.playCount + 3 * (localCount[$0.id] ?? 0) }
            let top = known.values.sorted { score($0) == score($1) ? $0.id < $1.id : score($0) > score($1) }

            // Today's: what you play at this time of day, then your most played and liked ones, shuffled for today.
            let liked = try TrackRecord.filter(Column("isFavorite") == true).fetchAll(db).shuffled(using: &generator)
            var daily: [LocalMix.Song] = []
            var used = Set<String>()
            let partName = switch part {
            case .morning: String(localized: "la mattina")
            case .afternoon: String(localized: "il pomeriggio")
            case .evening: String(localized: "la sera")
            case .night: String(localized: "di notte")
            }
            for id in atThisTime.keys.sorted(by: { (atThisTime[$0]!, $1) > (atThisTime[$1]!, $0) }).prefix(size / 2) {
                guard let track = known[id], used.insert(id).inserted else { continue }
                daily.append(.init(track: track, reason: String(localized: "Lo ascolti spesso \(partName)")))
            }
            for track in liked.prefix(size / 3) where used.insert(track.id).inserted {
                daily.append(.init(track: track, reason: String(localized: "Tra i tuoi brani piaciuti")))
            }
            for track in top.prefix(size * 2).shuffled(using: &generator) where daily.count < size && used.insert(track.id).inserted {
                daily.append(.init(track: track, reason: String(localized: "Uno dei tuoi più ascoltati")))
            }
            if daily.count >= 8 {
                mixes.append(LocalMix(kind: .daily, title: MixCalendar.title(for: now, calendar: calendar),
                                      subtitle: String(localized: "Il tuo mix di oggi"),
                                      description: String(localized: "Quello che ascolti di solito \(partName), con i tuoi preferiti intorno. Cambia ogni giorno."),
                                      songs: daily.shuffled(using: &generator)))
            }

            let topSongs = top.prefix(size).map { LocalMix.Song(track: $0, reason: nil) }
            if topSongs.count >= 8 {
                mixes.append(LocalMix(kind: .top, title: String(localized: "I più ascoltati"), subtitle: String(localized: "I brani che senti di più"),
                                      description: String(localized: "I tuoi brani più ascoltati, dal primo in giù."), songs: Array(topSongs)))
            }

            // Riscopri: played at least 3 times, never in the last 60 days.
            let cutoff = now.addingTimeInterval(-60 * 86_400)
            let forgotten = top.filter { score($0) >= 3 && (lastPlayed[$0.id].map { $0 < cutoff } ?? true) }
            let rediscover = forgotten.prefix(size * 2).shuffled(using: &generator).prefix(size).map { track -> LocalMix.Song in
                guard let last = lastPlayed[track.id] else { return .init(track: track, reason: String(localized: "Non lo ascolti da un po'")) }
                let months = max(2, Int(now.timeIntervalSince(last) / (30 * 86_400)))
                return .init(track: track, reason: months >= 12 ? String(localized: "Non lo ascolti da più di un anno") : String(localized: "Non lo ascolti da \(months) mesi"))
            }
            if rediscover.count >= 8 {
                mixes.append(LocalMix(kind: .rediscover, title: String(localized: "Riscopri"), subtitle: String(localized: "Li amavi, non li senti da un po'"),
                                      description: String(localized: "Brani che hai ascoltato tanto e poi lasciato lì."), songs: Array(rediscover)))
            }

            let likedSongs = liked.prefix(size).map { LocalMix.Song(track: $0, reason: nil) }
            if likedSongs.count >= 8 {
                mixes.append(LocalMix(kind: .liked, title: String(localized: "Piaciuti"), subtitle: String(localized: "Un giro diverso ogni giorno"),
                                      description: String(localized: "I tuoi brani piaciuti, mescolati in modo diverso ogni giorno."), songs: Array(likedSongs)))
            }
            return mixes
        }
    }
}
