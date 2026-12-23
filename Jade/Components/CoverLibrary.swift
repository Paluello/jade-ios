import ImageIO
import SwiftUI
import UIKit
import JadeCore
import JellyfinKit

/// The covers on this iPhone (`CoverStore`), as images for the screens and the lock screen.
///
/// The small ones come down for the whole library, on Wi-Fi, after it has been read. The large ones come with
/// the downloaded albums, or the first time a page shows them.
@MainActor
final class CoverLibrary {
    nonisolated let loader: CoverLoader
    nonisolated var store: CoverStore { loader.store }
    /// The way to Jellyfin right now; nil when signed out or offline.
    var session: @MainActor () -> JellyfinSession? = { nil }
    /// Whether covers nobody is looking at may come down now (Wi-Fi).
    var mayFill: @MainActor () -> Bool = { false }

    private let memory = NSCache<NSString, UIImage>()
    private var fillTask: Task<Void, Never>?

    init() {
        let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        var folder = support.appendingPathComponent("Jade/Covers", isDirectory: true)
        // Every image is saved here by hand: no second copy in a web cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 6
        loader = CoverLoader(store: CoverStore(folder: folder), transport: URLSessionTransport(session: URLSession(configuration: configuration)))
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        memory.totalCostLimit = 64 << 20
    }

    /// Already in memory: shown at once, without a flash of the placeholder.
    func cached(_ ref: CoverRef, pixels: Int) -> UIImage? {
        memory.object(forKey: Self.key(ref, pixels))
    }

    /// What is on the device now, even if smaller or older than asked.
    func stored(_ ref: CoverRef, pixels: Int) async -> UIImage? {
        guard let file = store.closestFile(for: ref, size: CoverSize(pixels: pixels)) else { return nil }
        return await Self.decode(file, pixels: pixels)
    }

    /// The right cover: from the device, else from Jellyfin (and then it stays on the device).
    func image(_ ref: CoverRef, pixels: Int) async -> UIImage? {
        guard let file = await file(ref, pixels: pixels), let image = await Self.decode(file, pixels: pixels) else { return nil }
        memory.setObject(image, forKey: Self.key(ref, pixels), cost: Int(image.size.width * image.size.height * image.scale * image.scale) * 4)
        return image
    }

    /// For the lock screen and the guests of a Jam: the best there is when Jellyfin can't be reached.
    func best(_ ref: CoverRef, pixels: Int) async -> UIImage? {
        if let image = await image(ref, pixels: pixels) { return image }
        return await stored(ref, pixels: pixels)
    }

    private func file(_ ref: CoverRef, pixels: Int) async -> URL? {
        let size = CoverSize(pixels: pixels)
        if let file = store.file(for: ref, size: size) { return file }
        guard let session = session() else { return nil }
        return try? await loader.file(for: ref, size: size, session: session)
    }

    // MARK: - Keeping them on the device

    /// Brings down what is missing: small covers for the library, large ones for the downloaded albums.
    /// `synced`: the library was just read to the end, so covers of what is no longer in it can go.
    func fill(from database: AppDatabase, synced: Bool) {
        guard fillTask == nil else { return }
        fillTask = Task(priority: .utility) { [weak self, loader] in
            defer { self?.fillTask = nil }
            guard let library = try? await database.coverRefs(), !Task.isCancelled else { return }
            if synced { loader.store.prune(keeping: library) }
            let way: @Sendable () async -> JellyfinSession? = { [weak self] in await self?.fillSession() }
            await loader.keep((try? await database.downloadedCoverRefs()) ?? [], size: .large, session: way)
            await loader.keep(library, size: .small, session: way)
        }
    }

    /// Songs were just asked for: their covers come along at once, both sizes. `allowed` is the downloads' own rule.
    func keep(albums refs: [CoverRef], allowed: @escaping @MainActor () -> Bool) {
        let way: @Sendable () async -> JellyfinSession? = { [weak self] in
            await MainActor.run { allowed() ? self?.session() : nil }
        }
        Task { [loader] in
            await loader.keep(refs, size: .large, session: way)
            await loader.keep(refs, size: .small, session: way)
        }
    }

    private func fillSession() -> JellyfinSession? { mayFill() ? session() : nil }

    /// Signing out.
    func reset() async {
        fillTask?.cancel()
        memory.removeAllObjects()
        await loader.reset()
    }

    // MARK: -

    private static func key(_ ref: CoverRef, _ pixels: Int) -> NSString { "\(ref.itemId)|\(ref.tag ?? "")|\(pixels)" as NSString }

    /// Decodes off the main thread, no larger than needed: a 44-point row doesn't hold a full cover in memory.
    private nonisolated static func decode(_ file: URL, pixels: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceShouldCacheImmediately: true,
                      kCGImageSourceThumbnailMaxPixelSize: pixels,
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }
}

/// An image of the library, filling the space it is given; `placeholder` while there is none.
struct CoverImage<Placeholder: View>: View {
    @Environment(AppModel.self) private var model
    let itemId: String?
    let tag: String?
    let pixels: Int
    let placeholder: Placeholder

    init(itemId: String?, tag: String?, pixels: Int, @ViewBuilder placeholder: () -> Placeholder) {
        self.itemId = itemId; self.tag = tag; self.pixels = pixels
        self.placeholder = placeholder()
    }

    private struct Request: Hashable {
        let ref: CoverRef
        let pixels: Int
        /// Asks again when Jellyfin is back or is reached another way.
        let offline: Bool
        let server: URL?
    }

    @State private var shown: (ref: CoverRef, image: UIImage)?

    private var ref: CoverRef? { itemId.map { CoverRef(itemId: $0, tag: tag) } }

    var body: some View {
        ZStack {
            if let image = current {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder
            }
        }
        .task(id: ref.map { Request(ref: $0, pixels: pixels, offline: model.isOffline, server: model.session?.baseURL) }) { await load() }
    }

    private var current: UIImage? {
        guard let ref else { return nil }
        if let image = model.covers.cached(ref, pixels: pixels) { return image }
        // The same album with a new cover keeps the old one until the new one is here.
        return shown?.ref.itemId == ref.itemId ? shown?.image : nil
    }

    private func load() async {
        guard let ref, !AppModel.isDemo else { return }
        if let image = model.covers.cached(ref, pixels: pixels) { shown = (ref, image); return }
        if shown?.ref.itemId != ref.itemId, let image = await model.covers.stored(ref, pixels: pixels), !Task.isCancelled {
            shown = (ref, image)
        }
        if let image = await model.covers.image(ref, pixels: pixels), !Task.isCancelled { shown = (ref, image) }
    }
}
