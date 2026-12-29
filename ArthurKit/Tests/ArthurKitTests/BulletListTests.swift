import XCTest
@testable import ArthurKit

final class BulletListTests: XCTestCase {
    private func pressReturn(_ text: String, at location: Int? = nil, length: Int = 0) -> String? {
        let selection = NSRange(location: location ?? (text as NSString).length, length: length)
        guard let edit = BulletList.returnKey(in: text, selection: selection) else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testReturnStartsTheNextBullet() {
        XCTAssertEqual(pressReturn("- milk"), "- milk\n- ")
        XCTAssertEqual(pressReturn("List\n- milk"), "List\n- milk\n- ")
    }

    func testSecondReturnEndsTheList() {
        XCTAssertEqual(pressReturn("- milk\n- "), "- milk\n")
        XCTAssertEqual(pressReturn("- "), "")
        XCTAssertEqual(pressReturn("- a\n- \nafter", at: 6), "- a\n\nafter")
    }

    func testReturnMidLineSplitsTheBullet() {
        XCTAssertEqual(pressReturn("- milk eggs", at: 6), "- milk\n-  eggs")
    }

    func testOrdinaryLinesAreLeftAlone() {
        XCTAssertNil(pressReturn("milk"))
        XCTAssertNil(pressReturn("-5 degrees"))
        XCTAssertNil(pressReturn("a - b"))
        XCTAssertNil(pressReturn("- milk", at: 0))
        XCTAssertNil(pressReturn("- milk\n"))
    }

    func testEmojiBeforeTheCursor() {
        XCTAssertEqual(pressReturn("- 🙂"), "- 🙂\n- ")
    }

    func testBulletLineRanges() {
        XCTAssertEqual(BulletList.lineRanges(in: "a\n- b\n\n- c"),
                       [NSRange(location: 2, length: 4), NSRange(location: 7, length: 3)])
        XCTAssertEqual(BulletList.lineRanges(in: ""), [])
    }
}
