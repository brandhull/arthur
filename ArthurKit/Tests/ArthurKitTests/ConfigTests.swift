import XCTest
@testable import ArthurKit

final class ConfigTests: XCTestCase {
    func testReadsTheBaserowSettingsOutOfTheOldConfig() throws {
        let old = #"{"craftLink":"x","inboxes":[],"baserowToken":"t","bitsDatabaseId":1,"bitsTableId":2,"pinOnTop":true}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(old.utf8))
        XCTAssertEqual(config, Config(baserowToken: "t", bitsDatabaseId: 1, bitsTableId: 2, pinOnTop: true))
        XCTAssertTrue(config.isConfigured)
    }

    func testTheLaterSaveWins() {
        let early = Config(baserowToken: "a", lastModified: Date(timeIntervalSince1970: 1))
        let late = Config(baserowToken: "b", lastModified: Date(timeIntervalSince1970: 2))
        XCTAssertEqual(Config.newer(early, late), late)
        XCTAssertEqual(Config.newer(late, early), late)
        XCTAssertEqual(Config.newer(nil, early), early)
    }
}
