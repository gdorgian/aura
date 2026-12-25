import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

final class SveaAdviceCheckTests: XCTestCase {
    private func day(_ n: Int) -> String { CorrelationEngine.shiftDay("2026-11-01", by: n)! }
    private func metric(_ n: Int, _ charge: Double) -> DailyMetric {
        DailyMetric(day: day(n), totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: charge, strain: nil, exerciseCount: nil)
    }

    func testDoneSkippedAndLearned() {
        var days = (0..<28).map { metric($0, 60) }
        for n in [21, 23, 25] { days[n] = metric(n, 70) }   // the mornings after the easy runs
        let proposals = [
            PlanProposal(day: day(20), sport: "run", intent: .easy, status: .completed),
            PlanProposal(day: day(22), sport: "run", intent: .easy, status: .completed),
            PlanProposal(day: day(24), sport: "run", intent: .easy, status: .completed),
            PlanProposal(day: day(26), sport: "strength", intent: .hard, status: .skipped, skipReason: .tired),
            PlanProposal(day: day(25), sport: "yoga", intent: .mobility, status: .declined),
        ]
        let lines = SveaAdviceCheck.lines(proposals: proposals, days: days, today: day(27), withCharge: true)
        XCTAssertTrue(lines.contains { $0.hasPrefix(day(26)) && $0.contains("skipped (too tired)") }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("yoga") }, "declined is not advice taken up")
        XCTAssertTrue(lines.contains { $0.hasPrefix("Easy sessions") && $0.contains("(3 times)") }, "\(lines)")
        XCTAssertFalse(SveaAdviceCheck.lines(proposals: proposals, days: days, today: day(27), withCharge: false)
            .contains { $0.contains("Charge") })
    }
}
