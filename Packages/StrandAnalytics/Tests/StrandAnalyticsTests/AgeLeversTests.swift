import XCTest
@testable import StrandAnalytics

final class AgeLeversTests: XCTestCase {
    func testBestIsTheBestFourWeeksInARowNotTheBestWeek() {
        // One 12,000-step week inside an ordinary year; the best four weeks held 8.
        var weeks: [Double?] = Array(repeating: 6, count: 20)
        weeks[3] = 12
        weeks[10...13] = [8, 8, 8, 8]
        XCTAssertEqual(AgeLevers.best(weeks, better: .higher, monthly: false), 8)
    }

    func testBestFollowsTheFactorsDirection() {
        let rhr: [Double?] = Array(repeating: 60, count: 10) + [54, 54, 54, 54] + Array(repeating: 58, count: 4)
        XCTAssertEqual(AgeLevers.best(rhr, better: .lower, monthly: false), 54)
        let sleep: [Double?] = Array(repeating: 5.5, count: 8) + Array(repeating: 7, count: 4) + Array(repeating: 6, count: 4)
        XCTAssertEqual(AgeLevers.best(sleep, better: .near(7.5), monthly: false), 7)
    }

    func testAMonthlyValueIsNotAveragedAgain() {
        var minutes: [Double?] = Array(repeating: 60, count: 14)
        minutes[5] = 140
        XCTAssertEqual(AgeLevers.best(minutes, better: .higher, monthly: true), 140)
    }

    func testTooLittleOrBrokenHistoryGivesNoBest() {
        XCTAssertNil(AgeLevers.best(Array(repeating: 6, count: 11), better: .higher, monthly: false))
        XCTAssertNotNil(AgeLevers.best(Array(repeating: 6, count: 12), better: .higher, monthly: false))
        XCTAssertNil(AgeLevers.best([], better: .higher, monthly: false))
        // Enough weeks, never four in a row.
        let gaps: [Double?] = (0..<30).map { $0 % 4 == 3 ? nil : 6 }
        XCTAssertNil(AgeLevers.best(gaps, better: .higher, monthly: false))
    }

    func testCapHoldsTheTargetAtTheBestInBothDirections() {
        XCTAssertEqual(AgeLevers.capped(14, from: 6, best: 8), 8)
        XCTAssertEqual(AgeLevers.capped(7, from: 6, best: 8), 7)
        XCTAssertEqual(AgeLevers.capped(42, from: 60, best: 54), 54)
        XCTAssertEqual(AgeLevers.capped(14, from: 6, best: nil), 14, "no history, no cap")
    }

    func testSomeoneAtOrPastTheirBestIsNotMoved() {
        XCTAssertEqual(AgeLevers.capped(14, from: 8, best: 8), 8)
        XCTAssertEqual(AgeLevers.capped(14, from: 9, best: 8), 9)
        XCTAssertEqual(AgeLevers.capped(42, from: 52, best: 54), 52)
        // Oversleeping: the best sits past the target, so the whole way to the target was reached before.
        XCTAssertEqual(AgeLevers.capped(7.5, from: 9, best: 7), 7.5)
    }

    func testTheBiggestLeverIsStableOnATie() {
        let moves: [(years: Double, key: String)] = [(0.2, "rhr"), (0.4, "steps"), (0.4 + 1e-12, "sleep"), (0.1, "hrv")]
        for order in [moves, moves.reversed()] {
            XCTAssertEqual(order.sorted(by: AgeLevers.outranks).map(\.key), ["sleep", "steps", "rhr", "hrv"])
        }
    }
}
