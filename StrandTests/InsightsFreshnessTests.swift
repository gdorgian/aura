import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// A12 (accuracy audit, 19 Dec 2026): the calorie goal of each day is kept, and a stored Insights report goes
/// stale when what it read changes.
@MainActor
final class InsightsFreshnessTests: XCTestCase {

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "insights-fresh-\(UUID().uuidString)")! }

    /// A12.2: a goal applies from the day it was in effect; before the first one, the goal is unknown.
    func testTheGoalOfEachDayIsKept() {
        let d = defaults()
        CalorieGoalHistory.record(day: "2026-12-01", kcal: 2_000, defaults: d)
        CalorieGoalHistory.record(day: "2026-12-10", kcal: 2_500, defaults: d)
        XCTAssertNil(CalorieGoalHistory.goal(on: "2026-11-30", defaults: d))
        XCTAssertEqual(CalorieGoalHistory.goal(on: "2026-12-01", defaults: d), 2_000)
        XCTAssertEqual(CalorieGoalHistory.goal(on: "2026-12-09", defaults: d), 2_000, "the goal in effect that day")
        XCTAssertEqual(CalorieGoalHistory.goal(on: "2026-12-12", defaults: d), 2_500)
    }

    /// Editing a log entry makes the stored report stale, without waiting for the next day.
    func testALogEditMakesTheStoredReportStale() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let d = defaults()
        let now = Date()
        _ = await repo.personalInsights(now: now, defaults: d)
        let first = try XCTUnwrap(PersonalInsightsStore.load(defaults: d))
        XCTAssertEqual(first.revision, PersonalInsightsStore.revision(defaults: .standard))
        await repo.addLogEntry(item: "alcohol", day: Repository.localDayKey(now), start: nil, source: .sheet)
        XCTAssertNotEqual(first.revision, PersonalInsightsStore.revision(defaults: .standard), "the edit bumped the revision")
    }

    func testChangedNightsChangeTheKey() {
        func metric(_ hrv: Double) -> DailyMetric {
            DailyMetric(day: "2026-12-01", totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: nil, avgHrv: hrv, recovery: 60, strain: nil, exerciseCount: nil)
        }
        XCTAssertNotEqual(PersonalInsightsStore.metricsKey([metric(50)]), PersonalInsightsStore.metricsKey([metric(51)]))
        XCTAssertEqual(PersonalInsightsStore.metricsKey([metric(50)]), PersonalInsightsStore.metricsKey([metric(50)]))
    }
}
