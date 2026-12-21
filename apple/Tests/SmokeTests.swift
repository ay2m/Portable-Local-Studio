import XCTest
@testable import Underss

final class SmokeTests: XCTestCase {
    func testStyleNoneLeavesPromptUntouched() {
        XCTAssertEqual(PromptStyle.none.apply(to: "a cat"), "a cat")
    }
}
