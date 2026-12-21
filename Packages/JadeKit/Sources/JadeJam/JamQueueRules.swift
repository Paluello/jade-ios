import Foundation

/// Checks a guest's edit against the host's queue as it is now. The host applies only edits that pass.
public enum JamQueueRules {
    /// A whole long album is fine; a thousand songs at once is a mistake or abuse.
    public static let maxTracksPerAdd = 200

    public enum Verdict: Equatable {
        case apply(JamEdit)
        /// The queue changed under the guest (or the edit makes no sense): the host just sends its state again.
        case stale
    }

    public static func check(_ edit: JamEdit, queueIds: [String], currentIndex: Int?) -> Verdict {
        switch edit {
        case .add(let tracks, let next):
            guard !tracks.isEmpty else { return .stale }
            return .apply(.add(tracks: Array(tracks.prefix(maxTracksPerAdd)), next: next))
        case .remove(let position, let trackId):
            guard queueIds.indices.contains(position), position != currentIndex, queueIds[position] == trackId else { return .stale }
            return .apply(edit)
        case .move(let from, let to, let trackId):
            let base = (currentIndex ?? -1) + 1
            let upcoming = base < queueIds.count ? Array(queueIds[base...]) : []
            guard upcoming.indices.contains(from), upcoming[from] == trackId, (0...upcoming.count).contains(to) else { return .stale }
            return .apply(edit)
        }
    }

    /// The same edit applied to a plain list (the guest's screen shows it at once, before the host answers).
    public static func applied(_ edit: JamEdit, to queue: [JamTrack], currentIndex: Int?) -> (queue: [JamTrack], currentIndex: Int?) {
        var queue = queue
        var current = currentIndex
        switch edit {
        case .add(let tracks, let next):
            if let index = current, next {
                queue.insert(contentsOf: tracks, at: min(index + 1, queue.count))
            } else {
                if queue.isEmpty { current = 0 }
                queue.append(contentsOf: tracks)
            }
        case .remove(let position, _):
            guard queue.indices.contains(position), position != current else { break }
            queue.remove(at: position)
            if let index = current, position < index { current = index - 1 }
        case .move(let from, let to, _):
            let base = (current ?? -1) + 1
            guard base <= queue.count else { break }
            var tail = Array(queue[base...])
            guard tail.indices.contains(from) else { break }
            let moving = tail.remove(at: from)
            let target = to > from ? to - 1 : to
            tail.insert(moving, at: min(max(target, 0), tail.count))
            queue.replaceSubrange(base..., with: tail)
        }
        return (queue, current)
    }
}
