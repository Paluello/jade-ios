import XCTest
@testable import JellyfinKit

final class ItemsTests: XCTestCase {
    let emptyPage = #"{"Items":[],"TotalRecordCount":0,"StartIndex":500}"#

    func testItemsQueryParameters() async throws {
        let page = emptyPage
        let transport = MockTransport { _ in (200, json(page)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "tok")
        _ = try await client.items(userId: "u1", kind: .track, startIndex: 500, limit: 500, minDateLastSaved: nil)
        let url = try XCTUnwrap(transport.requests.first?.url)
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.path, "/Items")
        XCTAssertEqual(query["IncludeItemTypes"], "Audio")
        XCTAssertEqual(query["StartIndex"], "500")
        XCTAssertEqual(query["Limit"], "500")
        XCTAssertEqual(query["Recursive"], "true")
        XCTAssertEqual(query["userId"], "u1")
        XCTAssertNil(query["MinDateLastSaved"])
    }

    func testArtistsUseAlbumArtistsEndpoint() async throws {
        let page = emptyPage
        let transport = MockTransport { _ in (200, json(page)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "tok")
        _ = try await client.items(userId: "u1", kind: .artist, startIndex: 0, limit: 500, minDateLastSaved: nil)
        XCTAssertEqual(transport.requests.first?.url?.path, "/Artists/AlbumArtists")
    }

    /// Jellyfin 10.9 and 10.10 answer 500 to `MinDateLastSaved`: the sync has to use the other name.
    func testMinDateLastSavedIsSentAsISO8601() async throws {
        let page = emptyPage
        let transport = MockTransport { _ in (200, json(page)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "tok")
        _ = try await client.items(userId: "u1", kind: .album, startIndex: 0, limit: 500, minDateLastSaved: Date(timeIntervalSince1970: 1_700_000_000))
        let url = transport.requests.first?.url?.absoluteString ?? ""
        XCTAssertTrue(url.contains("MinDateLastSavedForUser=2023-11-14T22:13:20Z"), url)
        XCTAssertFalse(url.contains("MinDateLastSaved="), url)
    }

    func testDecodesTrack() async throws {
        let body = #"""
        {"Items":[{"Id":"t1","Name":"Jòga","AlbumId":"al1","AlbumArtist":"Björk","ArtistItems":[{"Id":"a1","Name":"Björk"},{"Id":"a2","Name":"Guest"}],
          "IndexNumber":3,"ParentIndexNumber":1,"RunTimeTicks":2400000000,"Container":"flac","DateCreated":"2024-05-01T10:20:30.1234567Z",
          "ImageTags":{"Primary":"img"}}],"TotalRecordCount":1,"StartIndex":0}
        """#
        let transport = MockTransport { _ in (200, json(body)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "tok")
        let page = try await client.items(userId: "u1", kind: .track, startIndex: 0, limit: 500, minDateLastSaved: nil)
        let item = try XCTUnwrap(page.items.first)
        XCTAssertEqual(page.totalRecordCount, 1)
        XCTAssertEqual(item.durationSeconds, 240.0)
        XCTAssertEqual(item.artistItems?.map(\.name), ["Björk", "Guest"])
        XCTAssertEqual(item.imageTags?["Primary"], "img")
        XCTAssertEqual(item.dateCreated, JellyfinDate.parse("2024-05-01T10:20:30.123Z"))
    }

    func testTicksToSeconds() {
        XCTAssertEqual(BaseItemDTO.seconds(fromTicks: 2_400_000_000), 240.0)
        XCTAssertNil(BaseItemDTO.seconds(fromTicks: nil))
    }
}
