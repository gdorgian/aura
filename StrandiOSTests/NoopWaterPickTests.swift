import XCTest
@testable import NOOP_Staging

/// Holding the glass on the first drink (water) must still reach the last one before the screen edge.
@MainActor
final class NoopWaterPickTests: XCTestCase {
    func testStepsShrinkSoBothEndsAreInReach() {
        let (left, right) = NoopWaterPage.steps(fingerX: 185, width: 370, left: 0, right: 8)
        XCTAssertEqual(left, 46)
        XCTAssertEqual(right, (370 - 16 - 185) / 8, accuracy: 0.01)
        XCTAssertLessThanOrEqual(185 + right * 8, 370 - 16)
    }

    func testRoomyStartKeepsTheUsualStepAndNeverGoesBelowTwenty() {
        XCTAssertEqual(NoopWaterPage.steps(fingerX: 185, width: 370, left: 2, right: 2).0, 46)
        XCTAssertEqual(NoopWaterPage.steps(fingerX: 40, width: 370, left: 8, right: 0).0, 20)
    }
}
