import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

final class SveaProfileTests: XCTestCase {
    private func day(_ n: Int) -> String { CorrelationEngine.shiftDay("2026-09-01", by: n)! }

    func testRoutineNeedsAWeekOfNights() {
        XCTAssertNil(SveaProfile.routineLine(bedtime: 23 * 60, wake: 7 * 60, nights: 5))
        XCTAssertEqual(SveaProfile.routineLine(bedtime: 23 * 60 + 20, wake: 7 * 60 + 5, nights: 14)?.text,
                       "Usually asleep by 23:20 and up at 07:05 (14 nights in the last three weeks).")
    }

    func testRecoveryCountsDaysBackToUsual() {
        // Every third day hard (strain 18); Charge 50 the morning after, 70 otherwise.
        var days: [DailyMetric] = []
        for n in 0..<60 {
            let hard = n % 3 == 0
            let afterHard = (n - 1) % 3 == 0
            days.append(DailyMetric(day: day(n), totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                                    lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil,
                                    recovery: afterHard ? 50 : 70, strain: hard ? 18 : 8, exerciseCount: nil))
        }
        let line = SveaProfile.recoveryLine(days: days)
        XCTAssertEqual(line?.grants, [.effort, .vitals])
        XCTAssertTrue(line?.text.contains("dips about") ?? false, line?.text ?? "nil")
        XCTAssertTrue(line?.text.contains("by day 2") ?? false, line?.text ?? "nil")
    }

    func testTooLittleDataSaysNothing() {
        XCTAssertNil(SveaProfile.recoveryLine(days: []))
        XCTAssertNil(SveaProfile.trainingLine([]))
    }
}
