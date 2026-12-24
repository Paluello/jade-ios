import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
import JellyfinKit
@testable import JadeServerKit

final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    let handler: @Sendable (URLRequest) throws -> (Int, String)

    init(handler: @escaping @Sendable (URLRequest) throws -> (Int, String)) {
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let (status, body) = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

struct Down: Error {}

let healthJSON = #"{"name":"Jade-Server","version":"1.0.0","jellyfin":"ok","slskd":"unreachable"}"#

let requestJSON = """
{"id":7,"user":{"id":"u1","name":"Mattia"},"state":"awaiting_approval","releaseGroupId":"rg","releaseId":"r",
 "artist":"Fontaines D.C.","title":"Romance","year":2024,"trackCount":11,"coverUrl":"https://c/rg",
 "stepDetail":null,"progress":null,"errorCode":null,"errorMessage":null,
 "checks":{"tracksMatch":true,"durationsOk":true,"tagged":true,"cover":true,"jellyfinRefreshed":true},
 "rejectReason":null,"createdAt":"2026-11-28T20:00:00Z","updatedAt":"2026-11-28T20:10:00Z",
 "finishedAt":"2026-11-28T20:10:00Z",
 "source":{"id":3,"username":"bob","folder":"Romance","path":"@@bob\\\\Romance","format":"flac","trackCount":11,
           "sizeBytes":300000000,"score":95.5,"autoOk":true,"status":"tried","detail":{}}}
"""

final class JadeServerClientTests: XCTestCase {
    // MARK: - The direct way

    private static let lan = URL(string: "http://192.168.1.171:8484")!
    private static let vpn = URL(string: "http://100.64.0.1:8484")!

    /// A Jade-Server that knows `key`, as jade-server 1.8.4 answers.
    private static func identityReply(_ request: URLRequest, key: String) -> (Int, String) {
        guard request.url?.path == "/api/v1/identity",
              let nonce = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
              let proof = JadeServerClient.proof(nonce: nonce, key: key) else { return (200, healthJSON) }
        return (200, #"{"name":"Jade-Server","proof":"\#(proof)"}"#)
    }

    /// The same value is checked in jade-server (tests/test_bridge.py).
    func testProofMatchesTheServer() {
        XCTAssertEqual(JadeServerClient.proof(nonce: String(repeating: "ab", count: 32), key: "t0k"), "285b7385d072c258cacd0e416e7c49dc79e2e8afe7b37e6a23b44f13f3d941ff")
    }

    func testDirectWayIsTheAddressThatProvesItself() async {
        let transport = ScriptedTransport { request in
            guard request.url?.host() == Self.vpn.host() else { throw Down() }
            return Self.identityReply(request, key: "t0k")
        }
        let found = await JadeServerClient.findDirect(among: [Self.lan, Self.vpn], key: "t0k", transport: transport)
        XCTAssertEqual(found?.url, Self.vpn)
        XCTAssertEqual(found?.proven, true)
        XCTAssertTrue(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
    }

    func testAnotherServerAtTheSameAddressIsRefused() async {
        let transport = ScriptedTransport { Self.identityReply($0, key: "someone else's") }
        let found = await JadeServerClient.findDirect(among: [Self.lan], key: "t0k", transport: transport)
        XCTAssertNil(found)
    }

    func testAnOlderServerIsFoundButNotProven() async {
        let transport = ScriptedTransport { request in
            request.url?.path == "/api/v1/health" ? (200, healthJSON) : (404, #"{"detail":"Not Found"}"#)
        }
        let found = await JadeServerClient.findDirect(among: [Self.lan], key: "t0k", transport: transport)
        XCTAssertEqual(found?.url, Self.lan)
        XCTAssertEqual(found?.proven, false)
    }

    func testDirectCandidatesSkipTheStandInAddress() {
        let jellyfin = URL(string: "http://100.64.0.1:8899")!
        XCTAssertEqual(JadeServerClient.directCandidates(saved: Self.lan, jellyfin: jellyfin),
                       [Self.lan, Self.vpn, URL(string: "https://100.64.0.1:8484")!])
        XCTAssertEqual(JadeServerClient.directCandidates(saved: URL(string: "http://jade-server.iroh")!, jellyfin: nil), [])
    }

    /// iOS closed the bridge's local listeners while Jade was suspended: the old port refuses, and the
    /// bridge opened again answers on a new one.
    private func suspendedBridge(_ failure: URLError.Code) -> ScriptedTransport {
        ScriptedTransport { request in
            if request.url?.port == 50001 { throw URLError(failure) }
            return (200, healthJSON)
        }
    }
    private let deadBridge = URL(string: "http://127.0.0.1:50001")!
    private let newBridge = URL(string: "http://127.0.0.1:50002")!

    func testADeadBridgeIsOpenedAgainAndTheCallRepeated() async throws {
        let transport = suspendedBridge(.cannotConnectToHost)
        let new = newBridge
        let client = JadeServerClient(baseURL: deadBridge, token: "tok", transport: transport, recover: { new })
        let health = try await client.health()
        XCTAssertEqual(health.name, "Jade-Server")
        XCTAssertEqual(transport.requests.map { $0.url?.absoluteString },
                       ["http://127.0.0.1:50001/api/v1/health", "http://127.0.0.1:50002/api/v1/health"])
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    }

    func testWithoutAWayBackTheServerIsUnreachable() async {
        let transport = suspendedBridge(.cannotConnectToHost)
        let client = JadeServerClient(baseURL: deadBridge, transport: transport, recover: { nil })
        do {
            _ = try await client.health()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? JadeServerError, .unreachable)
        }
        XCTAssertEqual(transport.requests.count, 1)
    }

    /// When the answer is lost the server may have done the work already: a request is not sent twice.
    func testAWriteIsRepeatedOnlyIfItNeverLeft() async throws {
        let new = newBridge
        for (failure, sent) in [(URLError.Code.networkConnectionLost, 1), (.timedOut, 1), (.cannotConnectToHost, 2)] {
            let transport = suspendedBridge(failure)
            let client = JadeServerClient(baseURL: deadBridge, transport: transport, recover: { new })
            _ = try? await client.send(try client.request("POST", "requests", body: Data("{}".utf8)))
            XCTAssertEqual(transport.requests.count, sent, "\(failure)")
        }
    }

    func testGuessesUseJellyfinHostOnPort8484() {
        let urls = JadeServerClient.guesses(nearJellyfin: URL(string: "https://music.casa.it:8920/jellyfin")!)
        XCTAssertEqual(urls.map(\.absoluteString), ["http://music.casa.it:8484", "https://music.casa.it:8484"])
    }

    func testTypedAddressTriesPort8484AndHttpFirst() throws {
        let urls = try JadeServerClient.candidates(from: "192.168.1.5")
        XCTAssertEqual(urls.first?.absoluteString, "http://192.168.1.5:8484")
        XCTAssertTrue(urls.map(\.absoluteString).contains("http://192.168.1.5"))
        let explicit = try JadeServerClient.candidates(from: "http://nas.local:9000")
        XCTAssertEqual(explicit.map(\.absoluteString), ["http://nas.local:9000"])
        XCTAssertThrowsError(try JadeServerClient.candidates(from: "  "))
    }

    func testFindSkipsAddressesThatAreNotJadeServer() async {
        let transport = ScriptedTransport { request in
            if request.url?.scheme == "http" { return (200, #"{"ServerName":"Jellyfin"}"#) }
            return (200, healthJSON)
        }
        let urls = [URL(string: "http://nas:8484")!, URL(string: "https://nas:8484")!]
        let found = await JadeServerClient.find(among: urls, transport: transport)
        XCTAssertEqual(found?.0.absoluteString, "https://nas:8484")
        XCTAssertEqual(found?.1.jellyfinOK, true)
        XCTAssertEqual(found?.1.slskdOK, false)
    }

    func testHealthWithSourcesAndCandidateOrigin() throws {
        let health = try JSONDecoder().decode(ServerHealth.self, from: Data(#"""
        {"name":"Jade-Server","version":"1.0.0","jellyfin":"ok","slskd":"disabled",
         "sources":[{"id":"import","name":"Cartella di importazione","ok":true}]}
        """#.utf8))
        XCTAssertEqual(health.sources?.map(\.name), ["Cartella di importazione"])
        XCTAssertNil(try JSONDecoder().decode(ServerHealth.self, from: Data(healthJSON.utf8)).sources)

        let local = try JSONDecoder().decode(RequestCandidate.self, from: Data(#"""
        {"id":1,"source":"import","sourceName":"Cartella di importazione","username":"","folder":"Romance",
         "format":"flac","trackCount":11,"sizeBytes":1,"score":90,"autoOk":true,"status":"new"}
        """#.utf8))
        XCTAssertEqual(local.origin, "Cartella di importazione")
        let old = try JSONDecoder().decode(RequestCandidate.self, from: Data(#"""
        {"id":2,"username":"bob","folder":"Romance","format":"flac","trackCount":11,"sizeBytes":1,
         "score":90,"autoOk":true,"status":"new"}
        """#.utf8))
        XCTAssertEqual(old.origin, "Server · bob")
    }

    func testFindReturnsNilWhenNothingAnswers() async {
        let transport = ScriptedTransport { _ in throw Down() }
        let found = await JadeServerClient.find(among: [URL(string: "http://nas:8484")!], transport: transport)
        XCTAssertNil(found)
    }

    func testSignInSendsJellyfinTokenAndKeepsServerToken() async throws {
        let transport = ScriptedTransport { _ in
            (200, #"{"token":"srv-token","user":{"id":"u1","name":"Mattia","isAdmin":true}}"#)
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, transport: transport)
        let link = try await client.signIn(jellyfinToken: "jf-token")
        XCTAssertEqual(link.token, "srv-token")
        XCTAssertEqual(link.user.name, "Mattia")
        let sent = transport.requests[0]
        XCTAssertEqual(sent.url?.absoluteString, "http://nas:8484/api/v1/auth/jellyfin")
        XCTAssertEqual(sent.httpMethod, "POST")
        let body = try JSONSerialization.jsonObject(with: sent.httpBody ?? Data()) as? [String: String]
        XCTAssertEqual(body?["token"], "jf-token")
    }

    func testRequestsCarryBearerTokenAndDecode() async throws {
        let transport = ScriptedTransport { _ in (200, "{\"requests\":[\(requestJSON)]}") }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "srv", transport: transport)
        let list = try await client.requests()
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer srv")
        XCTAssertEqual(list.first?.status, .awaitingApproval)
        XCTAssertEqual(list.first?.source?.username, "bob")
        XCTAssertEqual(list.first?.checks?.durationsOk, true)
        XCTAssertNotNil(list.first?.finishedDate)
    }

    func testWaitingRequestWithCopiesAndStoryDecodes() async throws {
        let json = """
        {"id":8,"user":{"id":"u1","name":"Mattia"},"state":"downloading","releaseGroupId":"rg","releaseId":"r",
         "artist":"Caparezza","title":"Prisoner 709","year":2017,"trackCount":16,"attempts":2,
         "wait":{"kind":"remote_queue","username":"rossi","place":37,"service":null,
                 "since":"2026-12-09T10:00:00Z","giveUpAt":"2026-12-09T10:30:00Z"},
         "copies":[{"id":4,"username":"bob","folder":"Prisoner 709","path":"x","format":"flac","trackCount":16,
                    "sizeBytes":1,"score":80,"autoOk":true,"status":"failed","detail":{},"problem":"peer_rejected",
                    "problemDetail":"File not shared.","freeSlot":true,"queueLength":0}],
         "events":[{"at":"2026-12-09T10:00:00Z","kind":"waiting_queue","data":{"username":"rossi","place":37}},
                   {"at":"2026-12-09T09:59:00Z","kind":"copy_chosen","data":{"username":"rossi","byYou":true}}]}
        """
        let transport = ScriptedTransport { _ in (200, json) }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "srv", transport: transport)
        let request = try await client.request(id: 8)
        XCTAssertEqual(request.wait?.isRemoteQueue, true)
        XCTAssertEqual(request.wait?.place, 37)
        XCTAssertNotNil(request.wait?.giveUpDate)
        XCTAssertEqual(request.copies?.first?.problem, "peer_rejected")
        XCTAssertEqual(request.copies?.first?.freeSlot, true)
        XCTAssertEqual(request.events?.first?.data["place"], "37")
        XCTAssertEqual(request.events?.last?.data["byYou"], "true")
        XCTAssertEqual(request.attempts, 2)
    }

    func testStatusSaysWhatIsDown() async throws {
        let json = #"{"soulseek":{"enabled":true,"reachable":true,"loggedIn":false},"jellyfin":{"reachable":true},"disk":{"freeBytes":900000000000}}"#
        let transport = ScriptedTransport { _ in (200, json) }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "srv", transport: transport)
        let status = try await client.status()
        XCTAssertEqual(transport.requests[0].url?.path, "/api/v1/status")
        XCTAssertEqual(status.problem, "Soulseek non è collegato. Le richieste aspettano che torni.")
    }

    func testExpiredTokenIsUnauthorized() async {
        let transport = ScriptedTransport { _ in (401, #"{"error":{"code":"invalid_token","message":"expired"}}"#) }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "old", transport: transport)
        do {
            _ = try await client.summary()
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? JadeServerError, .unauthorized)
        }
    }

    func testAPIErrorsKeepCodeAndMessage() async {
        let transport = ScriptedTransport { _ in (409, #"{"error":{"code":"invalid_state","message":"nope"}}"#) }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        do {
            _ = try await client.approve(id: 1)
            XCTFail("expected api error")
        } catch {
            XCTAssertEqual(error as? JadeServerError, .api(code: "invalid_state", message: "nope"))
        }
    }

    func testRejectAndSearchBuildTheRightRequests() async throws {
        let transport = ScriptedTransport { request in
            if request.url?.path.hasSuffix("search") == true { return (200, #"{"albums":[]}"#) }
            return (200, requestJSON)
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        _ = try await client.reject(id: 7, reason: "copia sbagliata", tryAnother: true)
        _ = try await client.searchAlbums("sigur rós")
        let reject = transport.requests[0]
        XCTAssertEqual(reject.url?.path, "/api/v1/requests/7/reject")
        let body = try JSONSerialization.jsonObject(with: reject.httpBody ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["tryAnother"] as? Bool, true)
        XCTAssertEqual(body?["reason"] as? String, "copia sbagliata")
        let search = URLComponents(url: transport.requests[1].url!, resolvingAgainstBaseURL: false)
        XCTAssertEqual(search?.queryItems?.first { $0.name == "q" }?.value, "sigur rós")
    }

    func testSendPlaysPostsAnArray() async throws {
        let transport = ScriptedTransport { _ in (200, #"{"accepted":2}"#) }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        let accepted = try await client.sendPlays([
            PlayUpload(trackId: "t1", startedAt: Date(timeIntervalSince1970: 0), secondsPlayed: 200, durationSeconds: 210, skipped: false),
            PlayUpload(trackId: "t2", startedAt: Date(timeIntervalSince1970: 60), secondsPlayed: 4, durationSeconds: nil, skipped: true),
        ])
        XCTAssertEqual(accepted, 2)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/v1/plays")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [[String: Any]])
        XCTAssertEqual(body.count, 2)
        XCTAssertEqual(body[0]["trackId"] as? String, "t1")
        XCTAssertEqual(body[0]["startedAt"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(body[0]["source"] as? String, "jade-ios")
        XCTAssertEqual(body[1]["skipped"] as? Bool, true)
    }

    func testSuggestionsDecodeAndRadioQuery() async throws {
        let body = #"{"status":"ok","generatedAt":"2026-11-29T10:00:00Z","tracks":[{"trackId":"t1","name":"Cuccurucucù","artist":"Franco Battiato","albumId":"al1","because":{"kind":"similar","artist":"Alice"}},{"trackId":"t2","name":"X","artist":"Y","albumId":null,"because":{"kind":"seed"}}]}"#
        let transport = ScriptedTransport { _ in (200, body) }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        let list = try await client.radio(artist: "Franco Battiato", limit: 20)
        XCTAssertEqual(list.tracks.map(\.trackId), ["t1", "t2"])
        XCTAssertFalse(list.isLearning)
        XCTAssertEqual(list.tracks[0].because.text, "Chi ascolta Alice ascolta anche questo")
        XCTAssertNil(list.tracks[1].because.text)
        let url = try XCTUnwrap(transport.requests.first?.url)
        XCTAssertEqual(url.path, "/api/v1/suggestions/radio")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "artist" }?.value, "Franco Battiato")
        XCTAssertEqual(query.first { $0.name == "limit" }?.value, "20")
        XCTAssertNil(query.first { $0.name == "trackId" })
    }

    func testReasonTexts() {
        XCTAssertEqual(SuggestionReason(kind: "favorite").text, "Tra i tuoi brani piaciuti")
        XCTAssertEqual(SuggestionReason(kind: "top", artist: "Battiato").text, "Ascolti spesso Battiato")
        XCTAssertEqual(SuggestionReason(kind: "related", artist: "Battiato", relation: "collaboration").text, "Ha collaborato con Battiato")
        XCTAssertEqual(SuggestionReason(kind: "tags", artist: "Battiato", tag: "art pop").text, "Come Battiato: art pop")
        XCTAssertEqual(SuggestionReason(kind: "genre", tag: "Jazz").text, "Perché ascolti Jazz")
        XCTAssertEqual(SuggestionReason(kind: "rediscover", months: 6).text, "Non lo ascolti da 6 mesi")
        XCTAssertEqual(SuggestionReason(kind: "rediscover", months: 14).text, "Non lo ascolti da più di un anno")
        XCTAssertNil(SuggestionReason(kind: "something-new").text, "unknown reasons from newer servers stay silent")
    }

    func testHideSendsKindAndKey() async throws {
        let transport = ScriptedTransport { request in
            request.httpMethod == "DELETE" ? (200, #"{"hidden":false}"#) : (200, #"{"hidden":true}"#)
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        try await client.hide(kind: "artist", key: "La Band", label: "La Band")
        try await client.unhide(kind: "artist", key: "La Band")
        let body = try JSONSerialization.jsonObject(with: transport.requests[0].httpBody ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["kind"] as? String, "artist")
        XCTAssertEqual(body?["key"] as? String, "La Band")
        XCTAssertEqual(transport.requests[1].httpMethod, "DELETE")
        XCTAssertEqual(transport.requests[1].url?.path, "/api/v1/suggestions/hidden")
    }

    func testLibraryHealthShare() throws {
        let json = #"{"tracks":200,"linked":{"recording":150,"artist":160,"releaseGroup":140},"artists":{"total":40,"profiled":38},"unlinkedAlbums":[{"album":"Vecchio","albumArtist":"Ignoto","tracks":12}],"indexedAt":"2026-11-29T10:00:00Z","indexing":false}"#
        let health = try JSONDecoder().decode(LibraryHealth.self, from: Data(json.utf8))
        XCTAssertEqual(health.linkedShare, 0.8, accuracy: 0.001)
        XCTAssertEqual(health.unlinkedAlbums.first?.tracks, 12)
    }

    func testEditionSummary() throws {
        let json = #"{"id":"e","title":"R","date":"2024-08-23","country":"GB","status":"Official","disambiguation":null,"formats":["CD"],"trackCount":11,"tracks":[]}"#
        let edition = try JSONDecoder().decode(Edition.self, from: Data(json.utf8))
        XCTAssertEqual(edition.summary, "2024 · GB · CD · 11 brani")
    }

    func testAlreadyInLibraryCarriesTheAlbumAndForceIsSent() async throws {
        let transport = ScriptedTransport { request in
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            if body?["force"] as? Bool == true { return (200, #"{"created":true,"request":"# + requestJSON + "}") }
            return (409, #"{"error":{"code":"already_in_library","message":"x","album":{"name":"Romance","artist":"Fontaines D.C.","how":"name","albumId":"a1"}}}"#)
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        do {
            _ = try await client.requestAlbum(releaseGroupId: "rg", releaseId: nil)
            XCTFail("expected already in library")
        } catch {
            XCTAssertEqual(error as? JadeServerError,
                           .alreadyInLibrary(OwnedAlbum(name: "Romance", artist: "Fontaines D.C.", how: "name", albumId: "a1")))
        }
        let response = try await client.requestAlbum(releaseGroupId: "rg", releaseId: nil, force: true)
        XCTAssertEqual(response.request.id, 7)
    }

    func testCheckupDecodesAndMoveSendsConfirmation() async throws {
        let checkup = """
        {"duplicates":[{"artist":"Sigur Rós","title":"Takk","reason":"name","copies":[
          {"id":"Sigur Rós/Takk (2005)","name":"Takk","artist":"Sigur Rós","albumId":"a1","tracks":11,"formats":["flac"],
           "sizeBytes":400000000,"recommended":true,"addedByJade":null,"canMove":true},
          {"id":"Sigur Ros/Takk...","name":"Takk...","artist":"Sigur Ros","albumId":"a2","tracks":11,"formats":["mp3"],
           "sizeBytes":90000000,"recommended":false,"addedByJade":{"requestId":4,"at":"2026-12-01T10:00:00Z"},"canMove":true}]}],
         "damaged":[{"kind":"incomplete","requestId":5,"artist":"X","title":"Y","expected":10,"found":7}],
         "stuck":[],"pathsKnown":true,"indexedAt":null,"indexing":false,"trashDays":30}
        """
        let transport = ScriptedTransport { request in
            if request.url?.path.hasSuffix("move-to-trash") == true {
                return (200, #"{"moved":[{"folder":"Sigur Ros/Takk...","batch":"checkup-1","movedAt":"x"}]}"#)
            }
            return (200, checkup)
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        let report = try await client.libraryCheckup()
        XCTAssertEqual(report.problemCount, 2)
        XCTAssertEqual(report.duplicates[0].copies[1].addedByJade?.requestId, 4)
        let moved = try await client.moveToTrash(folders: ["Sigur Ros/Takk..."])
        XCTAssertEqual(moved.first?.batch, "checkup-1")
        let body = try JSONSerialization.jsonObject(with: transport.requests[1].httpBody ?? Data()) as? [String: Any]
        XCTAssertEqual(body?["confirm"] as? Bool, true)
        XCTAssertEqual(body?["folders"] as? [String], ["Sigur Ros/Takk..."])
    }

    func testLyricsReportChangesAndSignal() async throws {
        let transport = ScriptedTransport { request in
            switch request.url?.path {
            case "/api/v1/lyrics/tracks/t1": return (200, #"{"trackId":"t1","status":"doubtful","reasons":["too_long"],"checkedAt":null,"changedAt":null}"#)
            case "/api/v1/lyrics/changes": return (200, #"{"trackIds":["t2"],"until":"2026-12-20T13:00:00Z"}"#)
            case "/api/v1/lyrics/signals": return (202, #"{"recorded":true}"#)
            default: return (404, #"{"error":{"code":"not_found","message":"x"}}"#)
            }
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "t", transport: transport)
        let report = try await client.lyricsReport(trackId: "t1")
        XCTAssertTrue(report.isDoubtful)
        XCTAssertTrue(report.explanation.contains("durata"))
        let changes = try await client.lyricsChanges(since: "2026-12-20T12:00:00Z")
        XCTAssertEqual(changes.trackIds, ["t2"])
        XCTAssertEqual(transport.requests[1].url?.query, "since=2026-12-20T12:00:00Z")
        let recorded = try await client.sendLyricsSignal(trackId: "t1")
        XCTAssertTrue(recorded)
        let body = try JSONSerialization.jsonObject(with: transport.requests[2].httpBody ?? Data()) as? [String: String]
        XCTAssertEqual(body, ["trackId": "t1", "kind": "closed_quickly"])
    }
}
