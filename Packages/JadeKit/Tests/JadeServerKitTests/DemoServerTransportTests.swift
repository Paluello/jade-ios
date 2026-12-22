import Foundation
import XCTest
import JellyfinKit
@testable import JadeServerKit

/// The demo server (screenshots) must answer every screen of the app with data the client can read.
final class DemoServerTransportTests: XCTestCase {
    let client = JadeServerClient(link: DemoServerTransport.link, transport: DemoServerTransport())

    func testMixesDecode() async throws {
        let mixes = try await client.mixes()
        XCTAssertEqual(mixes.first?.featured, true)
        XCTAssertEqual(mixes.first?.mood, "chill")
        XCTAssertGreaterThanOrEqual(mixes.count, 3)
        let detail = try await client.mix(id: mixes[0].id)
        XCTAssertEqual(detail.mix.title, "Lunedì sera")
        XCTAssertEqual(detail.tracks.count, detail.mix.trackCount)
        XCTAssertNotNil(detail.tracks.first?.because.text)
        let english = try await client.mix(id: mixes[0].id, language: "en")
        XCTAssertEqual(english.mix.title, "Monday evening")
        let again = try await client.refreshMix(id: mixes[0].id)
        XCTAssertEqual(again.mix.id, mixes[0].id)
        let options = try await client.mixOptions()
        XCTAssertEqual(options.minutes, [30, 60, 120])
        let made = try await client.createMix(mood: "chill", seed: .genre(options.genres[0].key), minutes: 60)
        XCTAssertEqual(made.mix.kind, "custom")
        try await client.deleteMix(id: made.mix.id)
    }

    func testNewReasonTexts() {
        XCTAssertEqual(SuggestionReason(kind: "time_of_day", daypart: "evening").text, "Lo ascolti spesso la sera")
        XCTAssertEqual(SuggestionReason(kind: "similar_track", artist: "Le Persiane", track: "Lampioni").text, "Simile a Lampioni di Le Persiane")
        XCTAssertEqual(SuggestionReason(kind: "mood", mood: "chill").text, "Per un momento tranquillo")
        XCTAssertEqual(SuggestionReason(kind: "sounds_like", artist: "Le Persiane", track: "Lampioni").text, "Suona come Lampioni di Le Persiane")
        XCTAssertEqual(SuggestionReason(kind: "played_with", artist: "Le Persiane", track: "Lampioni").text, "Lo ascolti spesso insieme a Lampioni")
        XCTAssertNil(SuggestionReason(kind: "qualcosa-di-nuovo").text)
    }

    func testEveryScreenDecodes() async throws {
        let health = try await client.health()
        XCTAssertEqual(health.version, "1.7.0")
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
