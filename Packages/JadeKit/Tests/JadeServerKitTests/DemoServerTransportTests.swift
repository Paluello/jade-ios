import Foundation
import XCTest
import JellyfinKit
@testable import JadeServerKit

/// The demo server (screenshots) must answer every screen of the app with data the client can read.
final class DemoServerTransportTests: XCTestCase {
    let client = JadeServerClient(link: DemoServerTransport.link, transport: DemoServerTransport())

    func testEveryScreenDecodes() async throws {
        let health = try await client.health()
        XCTAssertEqual(health.version, "1.2.1")
        XCTAssertEqual(health.sources?.map(\.id), ["import"])

        let albums = try await client.searchAlbums("Big Thief")
        XCTAssertTrue(albums.contains { $0.inLibrary == true })
        XCTAssertTrue(albums.contains { $0.isRequested })
        XCTAssertFalse(try await client.searchArtists("Big Thief").isEmpty)
        XCTAssertFalse(try await client.searchSongs("Big Thief").isEmpty)
        let detail = try await client.album(id: "demo-rg-capacity")
        XCTAssertEqual(detail.defaultEdition?.trackCount, 11)
        XCTAssertFalse(try await client.artist(id: "demo-mb-bigthief").albums.isEmpty)

        let requests = try await client.requests()
        XCTAssertEqual(requests.first?.status, .awaitingApproval)
        XCTAssertTrue(requests.contains { $0.isWorking })
        XCTAssertEqual(try await client.request(id: 41).source?.sourceName, "Cartella di importazione")
        XCTAssertEqual(try await client.summary().needsYou, 1)

        let forYou = try await client.forYou()
        XCTAssertTrue(forYou.tracks.allSatisfy { $0.because.text != nil })
        XCTAssertFalse(try await client.rediscover().tracks.isEmpty)
        XCTAssertFalse(try await client.hidden().isEmpty)
        _ = try await client.libraryHealth()
        _ = try await client.playsSummary()

        let checkup = try await client.libraryCheckup()
        XCTAssertEqual(checkup.duplicates.count, 2)
        XCTAssertTrue(checkup.duplicates.allSatisfy { $0.copies.first?.recommended == true })
        XCTAssertEqual(checkup.damaged.count, 1)
        _ = try await client.trash()
    }

    func testUnknownCallIsAnAPIError() async {
        do {
            _ = try await client.approve(id: 999)
            XCTFail("expected an error")
        } catch JadeServerError.api(let code, _) {
            XCTAssertEqual(code, "not_found")
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
