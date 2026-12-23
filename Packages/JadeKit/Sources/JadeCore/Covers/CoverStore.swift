import Foundation

/// The sizes covers are kept in. Screens ask for any width and get the next one up.
public enum CoverSize: Int, CaseIterable, Sendable {
    /// Lists and grids: kept for the whole library.
    case small = 400
    /// Album page, player and artist photo: kept for downloaded albums and for what has been opened.
    case large = 1200

    public init(pixels: Int) {
        self = Self.allCases.first { $0.rawValue >= pixels } ?? .large
    }
}

/// An image on Jellyfin. The tag changes when the image does; without one, any version will do.
public struct CoverRef: Hashable, Sendable {
    public let itemId: String
    public let tag: String?

    public init(itemId: String, tag: String?) { self.itemId = itemId; self.tag = tag }
}

/// Covers kept on the device as plain files, one per image and size.
///
/// They are found by album, not by web address: Jellyfin's address changes between home, a VPN and Jade-Server's
/// bridge (which gets a new one at every launch), so an ordinary web cache would keep missing.
public final class CoverStore: @unchecked Sendable {
    private struct Key: Hashable { let itemId: String; let size: CoverSize }
    private struct Entry { let tag: String; let bytes: Int64 }

    private let folder: URL
    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]

    /// Reads what is already in `folder`, creating it if needed.
    public init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for file in files {
            guard let (key, tag) = Self.parse(file.lastPathComponent) else { continue }
            let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            entries[key] = Entry(tag: tag, bytes: bytes)
        }
    }

    /// The image in this size, if it is here and still the current one.
    public func file(for ref: CoverRef, size: CoverSize) -> URL? {
        let key = Key(itemId: Self.safe(ref.itemId), size: size)
        return lock.withLock {
            guard let entry = entries[key], ref.tag == nil || entry.tag == Self.safe(ref.tag ?? "") else { return nil }
            return url(key, entry)
        }
    }

    /// The closest thing on the device (another size, or the version before): shown while the right one
    /// comes down, and offline.
    public func closestFile(for ref: CoverRef, size: CoverSize) -> URL? {
        let id = Self.safe(ref.itemId)
        let tag = ref.tag.map(Self.safe)
        return lock.withLock {
            let found = CoverSize.allCases.compactMap { size in entries[Key(itemId: id, size: size)].map { (size, $0) } }
            let current = found.filter { tag == nil || $0.1.tag == tag }
            let candidates = current.isEmpty ? found : current
            let best = candidates.first { $0.0.rawValue >= size.rawValue } ?? candidates.last
            return best.map { url(Key(itemId: id, size: $0.0), $0.1) }
        }
    }

    @discardableResult
    public func save(_ data: Data, for ref: CoverRef, size: CoverSize) throws -> URL {
        let key = Key(itemId: Self.safe(ref.itemId), size: size)
        let entry = Entry(tag: Self.safe(ref.tag ?? ""), bytes: Int64(data.count))
        return try lock.withLock {
            let destination = url(key, entry)
            try data.write(to: destination, options: .atomic)
            // The version before has another name.
            if let old = entries[key], old.tag != entry.tag { try? FileManager.default.removeItem(at: url(key, old)) }
            entries[key] = entry
            return destination
        }
    }

    /// Drops the images of what is no longer in the library.
    public func prune(keeping refs: [CoverRef]) {
        let ids = Set(refs.map { Self.safe($0.itemId) })
        lock.withLock {
            for (key, entry) in entries where !ids.contains(key.itemId) {
                try? FileManager.default.removeItem(at: url(key, entry))
                entries[key] = nil
            }
        }
    }

    public func removeAll() {
        lock.withLock {
            for (key, entry) in entries { try? FileManager.default.removeItem(at: url(key, entry)) }
            entries = [:]
        }
    }

    public var bytes: Int64 { lock.withLock { entries.values.reduce(0) { $0 + $1.bytes } } }

    // MARK: - File names: <item>_<size>_<tag>

    private func url(_ key: Key, _ entry: Entry) -> URL {
        folder.appendingPathComponent("\(key.itemId)_\(key.size.rawValue)_\(entry.tag)")
    }

    private static func parse(_ name: String) -> (Key, String)? {
        let parts = name.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, let size = Int(parts[1]).flatMap(CoverSize.init(rawValue:)) else { return nil }
        return (Key(itemId: String(parts[0]), size: size), String(parts[2]))
    }

    /// Ids and tags are hexadecimal on Jellyfin; anything else is kept out of the file names.
    private static func safe(_ text: String) -> String {
        text.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
