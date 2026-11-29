import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import JellyfinKit

final class PlaylistTests: XCTestCase {
    func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    func client(_ body: String) -> (JellyfinClient, MockTransport) {
        let transport = MockTransport { _ in (200, json(body)) }
        return (JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t"), transport)
    }

    func testPlaylistsQuery() async throws {
        let (c, transport) = client(#"{"Items":[{"Id":"p1","Name":"Estate","Type":"Playlist","ChildCount":12}],"TotalRecordCount":1,"StartIndex":0}"#)
        let page = try await c.playlists(userId: "u1")
        XCTAssertEqual(page.items.map(\.id), ["p1"])
        XCTAssertEqual(page.items.first?.type, "Playlist")
        XCTAssertEqual(page.items.first?.childCount, 12)
        let url = try XCTUnwrap(transport.requests.first?.url)
        XCTAssertEqual(url.path, "/Items")
        let q = query(url)
        XCTAssertEqual(q["IncludeItemTypes"], "Playlist")
        XCTAssertEqual(q["Recursive"], "true")
        XCTAssertEqual(q["userId"], "u1")
        XCTAssertEqual(q["MediaTypes"], "Audio")
    }

    func testPlaylistItemsQuery() async throws {
        let (c, transport) = client(#"{"Items":[{"Id":"t1","Name":"A","Type":"Audio"}],"TotalRecordCount":1,"StartIndex":0}"#)
        let page = try await c.playlistItems(userId: "u1", playlistId: "p1", startIndex: 200, limit: 200)
        XCTAssertEqual(page.items.first?.type, "Audio")
        let url = try XCTUnwrap(transport.requests.first?.url)
        XCTAssertEqual(url.path, "/Playlists/p1/Items")
        let q = query(url)
        XCTAssertEqual(q["userId"], "u1")
        XCTAssertEqual(q["StartIndex"], "200")
        XCTAssertEqual(q["Limit"], "200")
        XCTAssertEqual(q["EnableUserData"], "true")
    }

    func testMarkPlayedSendsDate() async throws {
        let (c, transport) = client("{}")
        try await c.markPlayed(userId: "u1", itemId: "t1", at: Date(timeIntervalSince1970: 1_764_400_000))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.path, "/UserPlayedItems/t1")
        let q = query(url)
        XCTAssertEqual(q["userId"], "u1")
        XCTAssertEqual(q["datePlayed"], "2025-11-29T07:06:40Z")
    }

    func testInstantMixQuery() async throws {
        let (c, transport) = client(#"{"Items":[{"Id":"t7","Name":"A","Type":"Audio"}],"TotalRecordCount":1,"StartIndex":0}"#)
        let page = try await c.instantMix(userId: "u1", itemId: "al1", limit: 50)
        XCTAssertEqual(page.items.map(\.id), ["t7"])
        let url = try XCTUnwrap(transport.requests.first?.url)
        XCTAssertEqual(url.path, "/Items/al1/InstantMix")
        XCTAssertEqual(query(url)["Limit"], "50")
        XCTAssertEqual(query(url)["userId"], "u1")
    }

    func testDownloadURL() {
        let session = JellyfinSession(baseURL: URL(string: "https://casa.it/jellyfin")!, serverId: "srv", userId: "u1", userName: "m", accessToken: "tok")
        let url = JellyfinURLs.download(session: session, itemId: "t1")
        XCTAssertEqual(url.path, "/jellyfin/Items/t1/Download")
        XCTAssertEqual(query(url)["api_key"], "tok")
    }
}
