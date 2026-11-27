import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import JellyfinKit

final class AuthTests: XCTestCase {
    let authResponse = #"{"AccessToken":"tok","ServerId":"srv","User":{"Id":"u1","Name":"mattia"}}"#

    func testAuthenticateSendsCredentialsAndParsesSession() async throws {
        let response = authResponse
        let transport = MockTransport { _ in (200, json(response)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport)
        let session = try await client.authenticate(username: "mattia", password: "segreto")

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/Users/AuthenticateByName")
        let body = try XCTUnwrap(request.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: String] })
        XCTAssertEqual(body["Username"], "mattia")
        XCTAssertEqual(body["Pw"], "segreto")

        XCTAssertEqual(session, JellyfinSession(baseURL: URL(string: "https://casa.it")!, serverId: "srv", userId: "u1", userName: "mattia", accessToken: "tok"))
    }

    func testAuthenticateWrongPasswordThrowsInvalidCredentials() async {
        let transport = MockTransport { _ in (401, Data()) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport)
        do {
            _ = try await client.authenticate(username: "mattia", password: "sbagliata")
            XCTFail("expected invalidCredentials")
        } catch {
            XCTAssertEqual(error as? JellyfinError, .invalidCredentials)
        }
    }

    func testTokenIsSentAfterLogin() async throws {
        let transport = MockTransport { _ in (200, json(#"{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}"#)) }
        let client = JellyfinClient(baseURL: URL(string: "https://casa.it")!, identity: testIdentity, transport: transport)
        let authed = await client.withToken("tok")
        _ = try await authed.publicInfo()
        let header = transport.requests.first?.value(forHTTPHeaderField: "Authorization") ?? ""
        XCTAssertTrue(header.contains(#"Token="tok""#), header)
    }

    func testClientFromSessionCarriesToken() async throws {
        let transport = MockTransport { _ in (200, json(#"{"ServerName":"Casa","Version":"10.10.3","Id":"abc"}"#)) }
        let session = JellyfinSession(baseURL: URL(string: "https://casa.it/jf")!, serverId: "s", userId: "u", userName: "n", accessToken: "tok2")
        let client = JellyfinClient(session: session, identity: testIdentity, transport: transport)
        _ = try await client.publicInfo()
        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "https://casa.it/jf/System/Info/Public")
        XCTAssertTrue((transport.requests.first?.value(forHTTPHeaderField: "Authorization") ?? "").contains(#"Token="tok2""#))
    }
}
