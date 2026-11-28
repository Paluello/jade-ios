import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import JellyfinKit

final class DiscoveryTests: XCTestCase {
    func testSubnetHostsOfASlash24() {
        let hosts = ServerDiscovery.subnetHosts(ip: "192.168.1.37", netmask: "255.255.255.0")
        XCTAssertEqual(hosts.count, 253)
        XCTAssertEqual(hosts.first, "192.168.1.1")
        XCTAssertEqual(hosts.last, "192.168.1.254")
        XCTAssertFalse(hosts.contains("192.168.1.37"))
    }

    func testLargeNetworksScanOnlyTheOwn24() {
        let hosts = ServerDiscovery.subnetHosts(ip: "10.0.5.9", netmask: "255.255.0.0")
        XCTAssertEqual(hosts.count, 253)
        XCTAssertTrue(hosts.allSatisfy { $0.hasPrefix("10.0.5.") })
    }

    func testInvalidInputGivesNothing() {
        XCTAssertEqual(ServerDiscovery.subnetHosts(ip: "fe80::1", netmask: "255.255.255.0"), [])
    }

    func testFindsTheServerThatAnswers() async {
        let info = #"{"ServerName":"Casa","Version":"10.10.3","Id":"srv1"}"#
        let transport = MockTransport { request in
            if request.url?.host == "192.168.1.20" { return (200, json(info)) }
            throw Unreachable()
        }
        let found = await ServerDiscovery.discover(hosts: ["192.168.1.10", "192.168.1.20", "192.168.1.30"],
                                                   identity: testIdentity, transport: transport)
        XCTAssertEqual(found.map(\.name), ["Casa"])
        XCTAssertEqual(found.first?.address, "http://192.168.1.20:8096")
    }

    func testSameServerOnTwoAddressesShowsOnce() async {
        let info = #"{"ServerName":"Casa","Version":"10.10.3","Id":"srv1"}"#
        let transport = MockTransport { _ in (200, json(info)) }
        let found = await ServerDiscovery.discover(hosts: ["jellyfin.local", "192.168.1.20"], identity: testIdentity, transport: transport)
        XCTAssertEqual(found.count, 1)
    }
}
