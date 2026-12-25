import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// The app side of experiments (9 Nov 2026): which record a night's outcome comes from, and when a stored
/// experiment is over. The statistics are covered by `ExperimentEngineTests` in StrandAnalytics.
final class ExperimentsTests: XCTestCase {

    private func metric(_ day: String, deep: Double? = nil, rhr: Int? = nil, efficiency: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 420, efficiency: efficiency, deepMin: deep, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: nil, recovery: nil, strain: nil, exerciseCount: nil)
    }

    private let plan = ExperimentPlan(id: "exp-t", title: "Magnesium", itemID: "magnesium",
                                      outcome: ExperimentOutcomes.outcome("deepMin")!, layout: .alternating,
                                      washout: 0, minimumPerSide: 7, plannedNights: 28, startDay: "2026-11-01")

    /// The evening of the 1st shows in the sleep that ends on the morning of the 2nd, filed under the 2nd.
    func testANightTakesTheNextMorningsRecord() {
        let nights = ExperimentOutcomes.byNight("deepMin", days: [metric("2026-11-02", deep: 81), metric("2026-11-03", deep: 64)])
        XCTAssertEqual(nights["2026-11-01"], 81)
        XCTAssertEqual(nights["2026-11-02"], 64)
        XCTAssertNil(nights["2026-11-03"])
    }

    func testNightsWithoutTheMeasureAreLeftOut() {
        let nights = ExperimentOutcomes.byNight("deepMin", days: [metric("2026-11-02", deep: nil), metric("2026-11-03", deep: 70)])
        XCTAssertEqual(nights.count, 1)
    }

    func testOutcomeValues() {
        XCTAssertEqual(ExperimentOutcomes.value("restingHr", in: metric("2026-11-02", rhr: 52)), 52)
        // Efficiency stored as a fraction reads as a percentage; one already in percent stays.
        XCTAssertEqual(ExperimentOutcomes.value("efficiency", in: metric("2026-11-02", efficiency: 0.91))!, 91, accuracy: 0.001)
        XCTAssertEqual(ExperimentOutcomes.value("efficiency", in: metric("2026-11-02", efficiency: 88))!, 88, accuracy: 0.001)
        XCTAssertNil(ExperimentOutcomes.value("nonsense", in: metric("2026-11-02", deep: 80)))
        XCTAssertEqual(ExperimentOutcomes.outcome("restingHr")?.better, .lower)
    }

    func testAPlanRunsToItsLastNight() {
        let e = StoredExperiment(plan: plan, stoppedAfter: nil, createdAt: 0)
        XCTAssertEqual(e.lastDay, "2026-11-28")
        XCTAssertFalse(e.isFinished(today: "2026-11-28"))
        XCTAssertTrue(e.isFinished(today: "2026-11-29"))
    }

    func testAStoppedPlanIsOverAtOnce() {
        let e = StoredExperiment(plan: plan, stoppedAfter: "2026-11-09", createdAt: 0)
        XCTAssertEqual(e.lastDay, "2026-11-09")
        XCTAssertTrue(e.isFinished(today: "2026-11-10"))
        XCTAssertTrue(e.isFinished(today: "2026-11-05"), "stopped means finished, whatever the date")
    }

    func testStoredExperimentsSurviveEncoding() throws {
        let e = StoredExperiment(plan: plan, stoppedAfter: "2026-11-09", createdAt: 7)
        let back = try JSONDecoder().decode([StoredExperiment].self, from: JSONEncoder().encode([e]))
        XCTAssertEqual(back, [e])
    }
}
