import Foundation

/// The songs the player goes through and which one is playing. Pure value logic, so it is testable.
public struct PlayQueue<Element: Sendable>: Sendable {
    public private(set) var items: [Element]
    public private(set) var index: Int

    public init(items: [Element] = [], index: Int = 0) {
        self.items = items
        self.index = items.isEmpty ? 0 : min(max(index, 0), items.count - 1)
    }

    public var current: Element? { items.indices.contains(index) ? items[index] : nil }
    public var hasNext: Bool { index + 1 < items.count }
    /// Songs after the current one.
    public var upcoming: ArraySlice<Element> { items.isEmpty ? [] : items[(index + 1)...] }

    public mutating func select(_ newIndex: Int) {
        guard items.indices.contains(newIndex) else { return }
        index = newIndex
    }

    /// "Riproduci dopo": right after the current song.
    public mutating func insertNext(_ new: [Element]) {
        guard !items.isEmpty else { items = new; index = 0; return }
        items.insert(contentsOf: new, at: index + 1)
    }

    /// "Aggiungi in coda": at the end.
    public mutating func append(_ new: [Element]) {
        if items.isEmpty { index = 0 }
        items.append(contentsOf: new)
    }

    /// Removes a song other than the one playing.
    public mutating func remove(at position: Int) {
        guard items.indices.contains(position), position != index else { return }
        items.remove(at: position)
        if position < index { index -= 1 }
    }

    /// Reorders songs after the current one. `source` and `destination` count from the first upcoming song.
    public mutating func moveUpcoming(from source: IndexSet, to destination: Int) {
        let base = index + 1
        guard base <= items.count else { return }
        var tail = Array(items[base...])
        let moving = source.sorted().filter { tail.indices.contains($0) }.map { tail[$0] }
        let before = source.filter { $0 < destination }.count
        for i in source.sorted(by: >) where tail.indices.contains(i) { tail.remove(at: i) }
        tail.insert(contentsOf: moving, at: min(max(destination - before, 0), tail.count))
        items.replaceSubrange(base..., with: tail)
    }

    /// Replaces the songs after the current one (shuffle, smart shuffle).
    public mutating func replaceUpcoming(_ new: [Element]) {
        guard !items.isEmpty else { items = new; index = 0; return }
        items.replaceSubrange((index + 1)..., with: new)
    }
}

/// The pure parts of shuffle and smart shuffle.
public enum SmartShuffle {
    /// Puts one suggestion after every `every` songs. Suggestions left over go at the end, so the music
    /// goes on after the last song.
    public static func interleave<E>(_ songs: [E], with suggestions: [E], every: Int) -> [E] {
        let step = max(every, 1)
        var result: [E] = []
        var pending = suggestions[...]
        for (offset, song) in songs.enumerated() {
            result.append(song)
            if (offset + 1) % step == 0, let next = pending.popFirst() { result.append(next) }
        }
        result.append(contentsOf: pending)
        return result
    }

    /// Shuffle off: the songs still to play go back in their `original` order. Songs added while
    /// shuffled (not in `original`) stay after them, in the order they have now.
    public static func restoreOrder<E, ID: Hashable>(_ upcoming: [E], original: [E], id: (E) -> ID) -> [E] {
        var available: [ID: Int] = [:]
        for song in upcoming { available[id(song), default: 0] += 1 }
        var taken: [ID: Int] = [:]
        var result: [E] = []
        for song in original {
            let key = id(song)
            if let left = available[key], left > 0 {
                available[key] = left - 1
                taken[key, default: 0] += 1
                result.append(song)
            }
        }
        var seen: [ID: Int] = [:]
        for song in upcoming {
            let key = id(song)
            seen[key, default: 0] += 1
            if seen[key]! > taken[key, default: 0] { result.append(song) }
        }
        return result
    }
}
