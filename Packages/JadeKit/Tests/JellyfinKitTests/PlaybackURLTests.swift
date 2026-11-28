import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import JellyfinKit

final class PlaybackURLTests: XCTestCase {
    let session = JellyfinSession(baseURL: URL(string: "https://casa.it/jellyfin")!, serverId: "srv", userId: "u1", userName: "mattia", accessToken: "tok")

    func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    func testAudioStreamURL() {
        let url = JellyfinURLs.audioStream(session: session, deviceId: "dev-1", itemId: "t1")
        XCTAssertEqual(url.path, "/jellyfin/Audio/t1/universal")
        let q = query(url)
        XCTAssertEqual(q["UserId"], "u1")
        XCTAssertEqual(q["DeviceId"], "dev-1")
        XCTAssertEqual(q["api_key"], "tok")
        XCTAssertTrue(q["Container"]?.contains("flac") == true)
        XCTAssertEqual(q["TranscodingContainer"], "mp4")
        XCTAssertEqual(q["AudioCodec"], "aac")
    }

    func testImageURL() {
        let url = JellyfinURLs.image(session: session, itemId: "al1", tag: "abc", maxWidth: 600)
        XCTAssertEqual(url.path, "/jellyfin/Items/al1/Images/Primary")
        let q = query(url)
        XCTAssertEqual(q["tag"], "abc")
        XCTAssertEqual(q["maxWidth"], "600")
        XCTAssertEqual(q["quality"], "90")
    }

    func testSetFavoriteSendsPostAndDelete() async throws {
        let transport = MockTransport { _ in (200, json("{}")) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        try await client.setFavorite(userId: "u1", itemId: "t1", isFavorite: true)
        try await client.setFavorite(userId: "u1", itemId: "t1", isFavorite: false)
        let requests = transport.requests
        XCTAssertEqual(requests.map(\.httpMethod), ["POST", "DELETE"])
        XCTAssertEqual(requests[0].url?.path, "/UserFavoriteItems/t1")
        XCTAssertEqual(query(requests[0].url!)["userId"], "u1")
    }

    func testFavoriteFlagDecoded() async throws {
        let body = #"{"Items":[{"Id":"t1","Name":"A","UserData":{"IsFavorite":true}},{"Id":"t2","Name":"B"}],"TotalRecordCount":2,"StartIndex":0}"#
        let transport = MockTransport { _ in (200, json(body)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        let page = try await client.items(userId: "u", kind: .track, startIndex: 0, limit: 500, minDateLastSaved: nil)
        XCTAssertEqual(page.items.map(\.isFavorite), [true, false])
        XCTAssertTrue(transport.requests[0].url!.absoluteString.contains("EnableUserData=true"))
    }
}
