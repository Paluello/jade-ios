import XCTest
import JellyfinKit
import JadeCore

final class SmokeTests: XCTestCase {
    func testPackagesImport() {
        XCTAssertEqual(JellyfinKitInfo.name, "JellyfinKit")
        XCTAssertEqual(JadeCoreInfo.name, "JadeCore")
    }
}
