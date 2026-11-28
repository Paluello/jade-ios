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
}
