import XCTest
@testable import Nuvio

final class RailFocusCacheTests: XCTestCase {
    func testRememberedCardsAreScopedAndResetTogether() {
        let cache = RailFocusCache()
        cache.remember("row-a#item", for: "row-a")
        cache.remember("row-b#item", for: "row-b")
        XCTAssertEqual(cache.remembered(for: "row-a"), "row-a#item")
        XCTAssertEqual(cache.remembered(for: "row-b"), "row-b#item")
        cache.reset()
        XCTAssertNil(cache.remembered(for: "row-a"))
        XCTAssertNil(cache.remembered(for: "row-b"))
    }
}
