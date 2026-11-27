import XCTest
@testable import JellyfinKit

final class ServerAddressTests: XCTestCase {
    func testHostWithoutSchemeTriesHttpsThenHttp() throws {
        XCTAssertEqual(try ServerAddress.candidates(from: "music.casa.it").map(\.absoluteString),
                       ["https://music.casa.it", "http://music.casa.it"])
    }

    func testTrailingSlashAndPathAreNormalized() throws {
        XCTAssertEqual(try ServerAddress.candidates(from: "https://casa.it/jellyfin/").map(\.absoluteString),
                       ["https://casa.it/jellyfin"])
    }

    func testIpWithPortWithoutScheme() throws {
        XCTAssertEqual(try ServerAddress.candidates(from: "192.168.1.5:8096").map(\.absoluteString),
                       ["https://192.168.1.5:8096", "http://192.168.1.5:8096"])
    }

    func testBlankInputThrows() {
        XCTAssertThrowsError(try ServerAddress.candidates(from: "  ")) { error in
            XCTAssertEqual(error as? JellyfinError, .invalidAddress)
        }
    }

    func testSurroundingWhitespaceIsIgnored() throws {
        XCTAssertEqual(try ServerAddress.candidates(from: "  http://nas.local:8096  ").map(\.absoluteString),
                       ["http://nas.local:8096"])
    }
}

final class ServerAddressBrowserPasteTests: XCTestCase {
    func testBrowserUrlWithWebAndFragment() throws {
        XCTAssertEqual(try ServerAddress.candidates(from: "http://192.168.1.5:8096/web/#/home.html").map(\.absoluteString),
                       ["http://192.168.1.5:8096"])
    }

    func testBrowserUrlUnderReverseProxyPath() throws {
        XCTAssertEqual(try ServerAddress.candidates(from: "https://casa.it/jellyfin/web/index.html?x=1").map(\.absoluteString),
                       ["https://casa.it/jellyfin"])
    }
}
