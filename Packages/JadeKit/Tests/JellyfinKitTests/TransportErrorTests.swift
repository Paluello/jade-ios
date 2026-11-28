import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import JellyfinKit

final class TransportErrorTests: XCTestCase {
    func client(throwing error: Error) -> JellyfinClient {
        JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: MockTransport { _ in throw error })
    }

    func testTimeoutIsNotOffline() async {
        do { _ = try await client(throwing: URLError(.timedOut)).publicInfo(); XCTFail() }
        catch { XCTAssertEqual(error as? JellyfinError, .timedOut) }
    }

    func testCannotConnectIsUnreachable() async {
        do { _ = try await client(throwing: URLError(.cannotConnectToHost)).publicInfo(); XCTFail() }
        catch { XCTAssertEqual(error as? JellyfinError, .serverUnreachable) }
    }

    func testCancellationStaysCancellation() async {
        do { _ = try await client(throwing: URLError(.cancelled)).publicInfo(); XCTFail() }
        catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    func testItemPagesUseLongerTimeoutAndNoMediaSources() async throws {
        let transport = MockTransport { _ in (200, json(#"{"Items":[],"TotalRecordCount":0,"StartIndex":0}"#)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        _ = try await client.items(userId: "u", kind: .track, startIndex: 0, limit: 500, minDateLastSaved: nil)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertGreaterThanOrEqual(request.timeoutInterval, 60)
        let url = request.url!.absoluteString
        XCTAssertFalse(url.contains("MediaSources"), url)
        XCTAssertTrue(url.contains("Container"), url)
    }

    func testBadDateDoesNotFailPage() async throws {
        let body = #"{"Items":[{"Id":"t1","Name":"A","DateCreated":"0001-01-01T00:00:00"},{"Id":"t2","Name":"B","DateCreated":"not a date"}],"TotalRecordCount":2,"StartIndex":0}"#
        let transport = MockTransport { _ in (200, json(body)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport, token: "t")
        let page = try await client.items(userId: "u", kind: .track, startIndex: 0, limit: 500, minDateLastSaved: nil)
        XCTAssertEqual(page.items.map(\.id), ["t1", "t2"])
        XCTAssertNil(page.items[1].dateCreated)
    }
}
