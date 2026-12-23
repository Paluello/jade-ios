import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import GRDB
import JellyfinKit
@testable import JadeCore

private final class ImageTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    var urls: [URL] { lock.withLock { _urls } }
    let answer: @Sendable (URL) throws -> (Int, Data)

    init(answer: @escaping @Sendable (URL) throws -> (Int, Data) = { _ in (200, Data("jpg".utf8)) }) { self.answer = answer }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        lock.withLock { _urls.append(url) }
        try await Task.sleep(for: .milliseconds(20))
        let (status, data) = try answer(url)
        return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

final class CoverTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("covers-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func session(_ address: String) -> JellyfinSession {
        JellyfinSession(baseURL: URL(string: address)!, serverId: "s", userId: "u", userName: "n", accessToken: "t")
    }

    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    func testSizesRoundUp() {
        XCTAssertEqual(CoverSize(pixels: 120), .small)
        XCTAssertEqual(CoverSize(pixels: 400), .small)
        XCTAssertEqual(CoverSize(pixels: 600), .large)
        XCTAssertEqual(CoverSize(pixels: 1000), .large)
        XCTAssertEqual(CoverSize(pixels: 5000), .large)
    }

    /// The bug: a cover seen at home was downloaded again (or missing offline) once the address changed.
    func testCoverIsFoundWhenJellyfinsAddressChanges() async throws {
        let transport = ImageTransport()
        let ref = CoverRef(itemId: "a1", tag: "x")
        _ = try await CoverLoader(store: CoverStore(folder: folder), transport: transport)
            .file(for: ref, size: .small, session: session("http://192.168.1.10:8096"))
        // Next launch, through the bridge.
        let again = CoverLoader(store: CoverStore(folder: folder), transport: transport)
        let file = try await again.file(for: ref, size: .small, session: session("http://127.0.0.1:50123"))
        XCTAssertEqual(try Data(contentsOf: file), Data("jpg".utf8))
        XCTAssertEqual(transport.urls.count, 1)
    }

    func testRowsWithoutTagUseTheAlbumsCover() throws {
        let store = CoverStore(folder: folder)
        try store.save(Data([1]), for: CoverRef(itemId: "a1", tag: "x"), size: .small)
        XCTAssertNotNil(store.file(for: CoverRef(itemId: "a1", tag: nil), size: .small))
        XCTAssertNil(store.file(for: CoverRef(itemId: "a2", tag: nil), size: .small))
    }

    func testChangedCoverReplacesTheOldOne() throws {
        let store = CoverStore(folder: folder)
        try store.save(Data([1]), for: CoverRef(itemId: "a1", tag: "old"), size: .small)
        let new = CoverRef(itemId: "a1", tag: "new")
        XCTAssertNil(store.file(for: new, size: .small))
        XCTAssertNotNil(store.closestFile(for: new, size: .small), "the old one shows until the new one is here")
        try store.save(Data([2, 3]), for: new, size: .small)
        XCTAssertEqual(files, ["a1_400_new"])
        XCTAssertEqual(store.bytes, 2)
    }

    func testClosestFilePrefersTheCurrentCoverThenALargerSize() throws {
        let store = CoverStore(folder: folder)
        let ref = CoverRef(itemId: "a1", tag: "x")
        try store.save(Data([1]), for: ref, size: .small)
        XCTAssertEqual(store.closestFile(for: ref, size: .large)?.lastPathComponent, "a1_400_x")
        try store.save(Data([1]), for: CoverRef(itemId: "a1", tag: "old"), size: .large)
        XCTAssertEqual(store.closestFile(for: ref, size: .large)?.lastPathComponent, "a1_400_x")
        try store.save(Data([1]), for: ref, size: .large)
        XCTAssertEqual(store.closestFile(for: ref, size: .large)?.lastPathComponent, "a1_1200_x")
    }

    func testPruneAndRemoveAll() throws {
        let store = CoverStore(folder: folder)
        for id in ["a1", "a2"] { try store.save(Data([1]), for: CoverRef(itemId: id, tag: "x"), size: .small) }
        store.prune(keeping: [CoverRef(itemId: "a2", tag: "y")])
        XCTAssertEqual(files, ["a2_400_x"])
        store.removeAll()
        XCTAssertEqual(files, [])
        XCTAssertEqual(store.bytes, 0)
    }

    func testManyViewsAskOnce() async throws {
        let transport = ImageTransport()
        let loader = CoverLoader(store: CoverStore(folder: folder), transport: transport)
        let session = session("http://h")
        try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<10 { group.addTask { try await loader.file(for: CoverRef(itemId: "a1", tag: "x"), size: .small, session: session) } }
            try await group.waitForAll()
        }
        XCTAssertEqual(transport.urls.count, 1)
    }

    func testAnotherWayDoesNotWaitForTheOneThatHangs() async throws {
        let transport = ImageTransport()
        let loader = CoverLoader(store: CoverStore(folder: folder), transport: transport)
        let ref = CoverRef(itemId: "a1", tag: "x")
        let (home, bridge) = (session("http://home"), session("http://bridge"))
        async let first = loader.file(for: ref, size: .small, session: home)
        async let second = loader.file(for: ref, size: .small, session: bridge)
        _ = try await (first, second)
        XCTAssertEqual(Set(transport.urls.compactMap(\.host)), ["home", "bridge"])
        XCTAssertEqual(files, ["a1_400_x"])
    }

    func testErrorPagesAreNotKept() async {
        let loader = CoverLoader(store: CoverStore(folder: folder), transport: ImageTransport { _ in (404, Data("no".utf8)) })
        let file = try? await loader.file(for: CoverRef(itemId: "a1", tag: "x"), size: .small, session: session("http://h"))
        XCTAssertNil(file)
        XCTAssertEqual(files, [])
    }

    func testKeepDownloadsOnlyWhatIsMissingAndGoesPastMissingImages() async throws {
        let transport = ImageTransport { $0.path.contains("a3") ? (404, Data()) : (200, Data([1])) }
        let store = CoverStore(folder: folder)
        try store.save(Data([1]), for: CoverRef(itemId: "a1", tag: "x"), size: .small)
        let session = session("http://h")
        await CoverLoader(store: store, transport: transport)
            .keep((1...8).map { CoverRef(itemId: "a\($0)", tag: "x") }, size: .small) { session }
        XCTAssertEqual(transport.urls.count, 7)
        XCTAssertEqual(files.count, 7)
    }

    func testKeepGivesUpWhenJellyfinIsGone() async {
        let transport = ImageTransport { _ in throw URLError(.cannotConnectToHost) }
        let session = session("http://h")
        await CoverLoader(store: CoverStore(folder: folder), transport: transport)
            .keep((1...100).map { CoverRef(itemId: "a\($0)", tag: "x") }, size: .small) { session }
        XCTAssertLessThan(transport.urls.count, 10)
    }

    func testKeepStopsWithoutASession() async {
        let transport = ImageTransport()
        await CoverLoader(store: CoverStore(folder: folder), transport: transport)
            .keep([CoverRef(itemId: "a1", tag: "x")], size: .small) { nil }
        XCTAssertEqual(transport.urls.count, 0)
    }

    func testResetLeavesNothingBehind() async throws {
        let transport = ImageTransport()
        let loader = CoverLoader(store: CoverStore(folder: folder), transport: transport)
        let session = session("http://h")
        let pending = Task { try await loader.file(for: CoverRef(itemId: "a1", tag: "x"), size: .small, session: session) }
        while transport.urls.isEmpty { await Task.yield() }
        await loader.reset()
        _ = try? await pending.value
        XCTAssertEqual(files, [])
    }

    func testRefsFromTheLibrary() async throws {
        let db = try AppDatabase.inMemory()
        try await db.writer.write { db in
            try AlbumRecord(id: "a1", name: "A", sortName: "a", imageTag: "x").insert(db)
            try AlbumRecord(id: "a2", name: "B", sortName: "b", imageTag: "y").insert(db)
            try AlbumRecord(id: "a3", name: "C", sortName: "c").insert(db)
            try ArtistRecord(id: "r1", name: "R", sortName: "r", imageTag: "z").insert(db)
            try TrackRecord(id: "t1", name: "T", albumId: "a2").insert(db)
        }
        let all = try await db.coverRefs()
        XCTAssertEqual(all.map(\.itemId), ["a1", "a2", "r1"])
        try await db.enqueueDownloads(trackIds: ["t1"])
        let downloaded = try await db.downloadedCoverRefs()
        XCTAssertEqual(downloaded, [CoverRef(itemId: "a2", tag: "y")])
    }
}
