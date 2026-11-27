import XCTest
@testable import JellyfinKit

final class PublicInfoTests: XCTestCase {
    func testPublicInfoDecodes() async throws {
        let transport = MockTransport { _ in (200, json(#"{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}"#)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport)
        let info = try await client.publicInfo()
        XCTAssertEqual(info.version, "10.10.3")
        XCTAssertEqual(info.serverName, "Casa")
        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "https://casa.it/System/Info/Public")
    }

    func testPathPrefixIsKept() async throws {
        let transport = MockTransport { _ in (200, json(#"{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}"#)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it/jellyfin")!, identity: testIdentity, transport: transport)
        _ = try await client.publicInfo()
        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "https://casa.it/jellyfin/System/Info/Public")
    }

    func testConnectFallsBackToHttp() async throws {
        let transport = MockTransport { request in
            if request.url?.scheme == "https" { throw Unreachable() }
            return (200, json(#"{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}"#))
        }
        let (client, _) = try await JellyfinClient.connect(input: "casa.it", identity: testIdentity, transport: transport)
        let base = await client.baseURL
        XCTAssertEqual(base.absoluteString, "http://casa.it")
    }

    func testOldVersionIsRejected() async {
        let transport = MockTransport { _ in (200, json(#"{"ServerName":"Casa","Version":"10.9.11","Id":"abc"}"#)) }
        do {
            _ = try await JellyfinClient.connect(input: "https://casa.it", identity: testIdentity, transport: transport)
            XCTFail("expected unsupportedVersion")
        } catch {
            XCTAssertEqual(error as? JellyfinError, .unsupportedVersion("10.9.11"))
        }
    }

    func testNoCandidateRespondsIsUnreachable() async {
        let transport = MockTransport { _ in throw Unreachable() }
        do {
            _ = try await JellyfinClient.connect(input: "casa.it", identity: testIdentity, transport: transport)
            XCTFail("expected serverUnreachable")
        } catch {
            XCTAssertEqual(error as? JellyfinError, .serverUnreachable)
        }
    }

    func testAuthorizationHeaderIdentifiesJade() async throws {
        let transport = MockTransport { _ in (200, json(#"{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}"#)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport)
        _ = try await client.publicInfo()
        let header = transport.requests.first?.value(forHTTPHeaderField: "Authorization") ?? ""
        XCTAssertTrue(header.hasPrefix(#"MediaBrowser Client="Jade""#), header)
        XCTAssertTrue(header.contains(#"DeviceId="dev-1""#))
        XCTAssertFalse(header.contains("Token="))
    }

    func testVersionComparison() {
        XCTAssertTrue(JellyfinClient.isSupported(version: "10.10.0"))
        XCTAssertTrue(JellyfinClient.isSupported(version: "10.11.2"))
        XCTAssertTrue(JellyfinClient.isSupported(version: "11.0.0"))
        XCTAssertFalse(JellyfinClient.isSupported(version: "10.9.11"))
        XCTAssertFalse(JellyfinClient.isSupported(version: "garbage"))
    }
}
