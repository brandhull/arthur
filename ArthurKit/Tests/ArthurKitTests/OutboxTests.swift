import XCTest
@testable import ArthurKit

final class OutboxTests: XCTestCase {
    func testAQueueFromTheFullAppStillLoads() throws {
        let json = """
        [{"id":"11111111-0000-0000-0000-000000000000","kind":"bit","text":"a","createdAt":0},
         {"id":"22222222-0000-0000-0000-000000000000","kind":"newPage","text":"body","title":"Title","folderId":"f","createdAt":0}]
        """
        let items = try JSONDecoder().decode([OutboxItem].self, from: Data(json.utf8))
        XCTAssertEqual(items.map(\.kind), [OutboxItem.bitKind, "newPage"])
        XCTAssertEqual(items[1].fullText, "Title\nbody")
    }

    func testOnlyOfflineErrorsQueue() {
        XCTAssertTrue(isClearlyOffline(URLError(.notConnectedToInternet)))
        XCTAssertFalse(isClearlyOffline(URLError(.timedOut)))
    }
}
