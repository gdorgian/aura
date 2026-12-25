import XCTest
@testable import StrandAnalytics

final class HeldStepsTests: XCTestCase {
    func testALockedStrapsHandfulYieldsToThePhone() {
        XCTAssertEqual(HeldSteps.phone(6_000, insteadOf: 8, mark: 8), 6_000)
        XCTAssertEqual(HeldSteps.phone(6_000, insteadOf: 12, mark: 8), 6_000, "a few more seconds came through")
        XCTAssertEqual(HeldSteps.phone(6_000, insteadOf: nil, mark: 0), 6_000)
    }

    func testAPersonWhoWalkedLittleKeepsTheStrapsCount() {
        XCTAssertNil(HeldSteps.phone(6_000, insteadOf: 8, mark: nil), "not locked: the number alone says nothing")
    }

    func testTheLargerCountNeverTheSum() {
        XCTAssertNil(HeldSteps.phone(2_500, insteadOf: 3_000, mark: 3_000), "locked at noon, the phone stayed at home")
        XCTAssertEqual(HeldSteps.phone(6_000, insteadOf: 3_000, mark: 3_000), 6_000)
        XCTAssertNil(HeldSteps.phone(nil, insteadOf: 8, mark: 8))
    }

    func testHistoryThatCameAfterAllKeepsTheDay() {
        XCTAssertNil(HeldSteps.phone(6_000, insteadOf: 4_800, mark: 8))
    }
}
