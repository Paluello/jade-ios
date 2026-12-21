import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import JadeServerKit

final class BridgeTests: XCTestCase {
    func testBridgeInfoDecodesAndAsksTheRightPath() async throws {
        let transport = ScriptedTransport { _ in
            (200, #"{"status":"online","ticket":"endpointabc","token":"t0k","alpn":"jade/bridge/1","endpointId":"e1"}"#)
        }
        let client = JadeServerClient(baseURL: URL(string: "http://nas:8484")!, token: "x", transport: transport)
        let info = try await client.bridge()
        XCTAssertEqual(info.ticket, "endpointabc")
        XCTAssertTrue(info.isUsable)
        XCTAssertEqual(transport.requests.first?.url?.path, "/api/v1/bridge")
        let offline = BridgeInfo(status: "failed", ticket: nil, token: "t", alpn: "jade/bridge/1", endpointId: nil)
        XCTAssertFalse(offline.isUsable)
    }

    func testHeaderIsALengthPrefixedJSONFrame() throws {
        let data = JadeBridge.header(token: "abc", target: .jellyfin)
        let length = Int(data[0]) << 24 | Int(data[1]) << 16 | Int(data[2]) << 8 | Int(data[3])
        XCTAssertEqual(length, data.count - 4)
        let body = try JSONSerialization.jsonObject(with: data.dropFirst(4)) as? [String: String]
        XCTAssertEqual(body, ["token": "abc", "target": "jellyfin"])
    }

    func testReplyKeepsTheBytesAfterIt() throws {
        var buffer = JadeBridge.frame(Data(#"{"ok":true}"#.utf8))
        XCTAssertNil(try JadeBridge.reply(in: buffer.prefix(5)))
        buffer.append(Data("HTTP/1.1".utf8))
        let (reply, rest) = try XCTUnwrap(try JadeBridge.reply(in: buffer))
        XCTAssertTrue(reply.ok)
        XCTAssertEqual(String(decoding: rest, as: UTF8.self), "HTTP/1.1")
        let (refused, _) = try XCTUnwrap(try JadeBridge.reply(in: JadeBridge.frame(Data(#"{"ok":false,"message":"not allowed"}"#.utf8))))
        XCTAssertFalse(refused.ok)
        XCTAssertEqual(refused.message, "not allowed")
    }

    func testLocalAddressKeepsThePath() {
        XCTAssertEqual(JadeBridge.local(URL(string: "https://music.casa.it:8920/jellyfin")!, port: 5050).absoluteString,
                       "http://127.0.0.1:5050/jellyfin")
        XCTAssertEqual(JadeBridge.local(URL(string: "http://192.168.1.5:8899")!, port: 80).absoluteString,
                       "http://127.0.0.1:80")
    }

    func testPairInviteFromQROrPaste() throws {
        let invite = try XCTUnwrap(JadeBridge.PairInvite("  jade://pair?t=endpointabc&c=ABCD-EFGH-JKLM&n=NAS \n"))
        XCTAssertEqual(invite.ticket, "endpointabc")
        XCTAssertEqual(invite.code, "ABCD-EFGH-JKLM")
        XCTAssertEqual(invite.name, "NAS")
        XCTAssertNil(JadeBridge.PairInvite("jade://jam?t=x&c=y"))
        XCTAssertNil(JadeBridge.PairInvite("jade://pair?t=x"))
        let body = try JSONSerialization.jsonObject(with: JadeBridge.pairHeader(code: "C").dropFirst(4)) as? [String: String]
        XCTAssertEqual(body, ["token": "C", "target": "pair"])
        let (reply, _) = try XCTUnwrap(try JadeBridge.reply(in: JadeBridge.frame(Data(#"{"ok":true,"token":"secret"}"#.utf8))))
        XCTAssertEqual(reply.token, "secret")
    }
}
