import XCTest
import JellyfinKit
@testable import JadeCore

final class SessionStoreTests: XCTestCase {
    let session = JellyfinSession(baseURL: URL(string: "https://casa.it")!, serverId: "srv", userId: "u1", userName: "mattia", accessToken: "tok")

    func testSessionRoundTrip() throws {
        let store = SessionStore(secrets: InMemorySecretStore())
        XCTAssertNil(try store.load())
        try store.save(session)
        XCTAssertEqual(try store.load(), session)
    }

    func testClearRemovesSession() throws {
        let store = SessionStore(secrets: InMemorySecretStore())
        try store.save(session)
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testCorruptDataLoadsAsNil() throws {
        let secrets = InMemorySecretStore()
        try secrets.write(Data("not json".utf8), for: SessionStore.key)
        XCTAssertNil(try SessionStore(secrets: secrets).load())
    }
}
