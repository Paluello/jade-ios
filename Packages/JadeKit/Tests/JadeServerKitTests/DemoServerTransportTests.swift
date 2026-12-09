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

        let albums = try await client.searchAlbums("Vento Basso")
        XCTAssertTrue(albums.contains { $0.inLibrary == true })
        XCTAssertTrue(albums.contains { $0.isRequested })
        let artists = try await client.searchArtists("Vento Basso")
        XCTAssertFalse(artists.isEmpty)
        let songs = try await client.searchSongs("Vento Basso")
        XCTAssertFalse(songs.isEmpty)
        let detail = try await client.album(id: "demo-rg-capacity")
        XCTAssertEqual(detail.defaultEdition?.trackCount, 11)
        let artistDetail = try await client.artist(id: "demo-mb-bigthief")
        XCTAssertFalse(artistDetail.albums.isEmpty)

        let requests = try await client.requests()
        XCTAssertEqual(requests.first?.status, .awaitingApproval)
        XCTAssertTrue(requests.contains { $0.isWorking })
        let request = try await client.request(id: 41)
        XCTAssertEqual(request.source?.sourceName, "Cartella di importazione")
        let summary = try await client.summary()
        XCTAssertEqual(summary.needsYou, 2)  // one to check, one that needs you
        let waiting = try await client.request(id: 42)
        XCTAssertEqual(waiting.wait?.isRemoteQueue, true)
        XCTAssertEqual(waiting.copies?.count, 3)
        XCTAssertFalse(waiting.events?.isEmpty ?? true)
        let needsYou = try await client.request(id: 44)
        XCTAssertEqual(needsYou.errorCode, "copies_exhausted")
        let status = try await client.status()
        XCTAssertNil(status.problem)

        let forYou = try await client.forYou()
        XCTAssertTrue(forYou.tracks.allSatisfy { $0.because.text != nil })
        let rediscover = try await client.rediscover()
        XCTAssertFalse(rediscover.tracks.isEmpty)
        let hidden = try await client.hidden()
        XCTAssertFalse(hidden.isEmpty)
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
