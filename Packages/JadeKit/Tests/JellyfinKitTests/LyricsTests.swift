import XCTest
@testable import JellyfinKit

final class LyricsTests: XCTestCase {
    func testDecodesSyncedLyrics() async throws {
        let body = #"{"Metadata":{"IsSynced":true},"Lyrics":[{"Text":"Uno","Start":0},{"Text":"Due","Start":50000000},{"Text":"","Start":90000000}]}"#
        let transport = MockTransport { _ in (200, json(body)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        let lyrics = try await client.lyrics(itemId: "t1")
        XCTAssertEqual(transport.requests.first?.url?.path, "/Audio/t1/Lyrics")
        XCTAssertEqual(lyrics?.isSynced, true)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["Uno", "Due", ""])
        XCTAssertEqual(lyrics?.lines[1].start, 5)
    }

    func testMissingLyricsIsNil() async throws {
        let transport = MockTransport { _ in (404, json("{}")) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        let lyrics = try await client.lyrics(itemId: "t1")
        XCTAssertNil(lyrics)
    }

    func testPlainLyricsWithoutTimes() async throws {
        let body = #"{"Metadata":{},"Lyrics":[{"Text":"Riga uno"},{"Text":"Riga due"}]}"#
        let transport = MockTransport { _ in (200, json(body)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        let lyrics = try await client.lyrics(itemId: "t1")
        XCTAssertEqual(lyrics?.isSynced, false)
        XCTAssertNil(lyrics?.activeLine(at: 10))
    }

    func testActiveLine() {
        let l = Lyrics(lines: [.init(text: "a", start: 1), .init(text: "b", start: 5), .init(text: "c", start: 9)], isSynced: true)
        XCTAssertNil(l.activeLine(at: 0.5))
        XCTAssertEqual(l.activeLine(at: 1), 0)
        XCTAssertEqual(l.activeLine(at: 6), 1)
        XCTAssertEqual(l.activeLine(at: 100), 2)
    }
}
