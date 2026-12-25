import XCTest
@testable import StrandTraining

final class NextSetLoadTests: XCTestCase {
    /// A working set on an 8–12 line with a set still to come.
    private func suggest(_ weight: Double?, _ reps: Int?, low: Int? = 8, high: Int? = 12, step: Double = 2.5,
                         warmup: Bool = false, drop: Bool = false, follows: Bool = true) -> Double? {
        NextSetLoad.suggest(weight: weight, reps: reps, repsLow: low, repsHigh: high, step: step,
                            isWarmup: warmup, isDrop: drop, nextWorkingSetFollows: follows)
    }

    private func assertWeight(_ value: Double?, _ expected: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let value else { return XCTFail("no offer", file: file, line: line) }
        XCTAssertEqual(value, expected, accuracy: 1e-6, file: file, line: line)
    }

    // MARK: Where the reps land

    func testTopOfTheRangeExactlyGoesUpOneStep() { assertWeight(suggest(100, 12), 102.5) }
    func testAboveTheTopGoesUpOneStep() { assertWeight(suggest(100, 14), 102.5) }
    func testOneUnderTheTopIsInsideTheRange() { XCTAssertNil(suggest(100, 11)) }
    func testBottomExactlyIsInsideTheRange() { XCTAssertNil(suggest(100, 8)) }
    func testOneUnderTheBottomGoesFivePercentLighter() { assertWeight(suggest(100, 7), 95) }

    // MARK: The 5 % cap on a rise

    func testCapKgLightWeightGetsNoOffer() {
        XCTAssertNil(suggest(40, 12))          // 2.5 of 40 is 6.25 %
        assertWeight(suggest(50, 12), 52.5)    // 2.5 of 50 is 5 % exactly
    }

    func testCapKgHeavyWeightGoesUp() { assertWeight(suggest(140, 12), 142.5) }

    func testCapLbSteps() {
        XCTAssertNil(suggest(95, 12, step: 5))           // 5 of 95 is 5.3 %
        assertWeight(suggest(100, 12, step: 5), 105)     // 5 %
        assertWeight(suggest(225, 12, step: 5), 230)
    }

    func testCapUsesTheWearersOwnSmallerStep() {
        // A bar loaded with 1.25 kg pairs steps 2.5; with 0.5 kg pairs it steps 1.
        assertWeight(suggest(40, 12, step: 1), 41)
    }

    // MARK: Going lighter

    func testRoundsDownToTheStepKg() { assertWeight(suggest(87, 7), 82.5) }     // 82.65 → 82.5
    func testRoundsDownToTheStepLb() { assertWeight(suggest(135, 7, step: 5), 125) } // 128.25 → 125

    func testAtLeastOneStepLighter() {
        // 5 % of 30 is 1.5, under one step: one step, 27.5.
        assertWeight(suggest(30, 5), 27.5)
        // Off the step: 21.5 − 2.5 = 19, down to 17.5.
        assertWeight(suggest(21.5, 5), 17.5)
    }

    func testNothingLeftToTakeOffGetsNoOffer() { XCTAssertNil(suggest(2.5, 5)) }

    // MARK: Single target

    func testASingleTargetIsBothEnds() {
        assertWeight(suggest(60, 5, low: 5, high: 5), 62.5)
        assertWeight(suggest(60, 4, low: 5, high: 5), 55)   // 57 → 55
        XCTAssertNil(suggest(60, 5, low: 5, high: 5, follows: false))
    }

    // MARK: No offer

    func testNoRangeGetsNoOffer() {
        XCTAssertNil(suggest(100, 12, low: nil, high: nil))
        XCTAssertNil(suggest(100, 12, low: 8, high: nil))
        XCTAssertNil(suggest(100, 12, low: 0, high: 12))
        XCTAssertNil(suggest(100, 12, low: 12, high: 8))
    }

    func testWarmupGetsNoOffer() { XCTAssertNil(suggest(100, 12, warmup: true)) }
    func testDropSetGetsNoOffer() { XCTAssertNil(suggest(100, 5, drop: true)) }
    func testLastWorkingSetGetsNoOffer() { XCTAssertNil(suggest(100, 12, follows: false)) }

    func testBodyweightGetsNoOffer() {
        XCTAssertNil(suggest(nil, 12))
        XCTAssertNil(suggest(0, 12))
        XCTAssertNil(suggest(100, nil))
        XCTAssertNil(suggest(100, 0))
    }
}
