import XCTest
import StrandAnalytics
import WhoopStore
import WhoopProtocol
@testable import NOOP_Staging

/// Detected activities and the day's strain (5 Nov 2026): a detected activity adds nothing as a session until
/// the wearer confirms it, and a discarded one still counts as effort through the day's heart rate.
final class DetectedActivityStrainTests: XCTestCase {
    private let day = "2026-11-10"
    /// 2026-11-10 18:00 UTC.
    private let evening = 1_794_333_600

    private func daily(strain: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: strain, exerciseCount: nil)
    }

    private func row(source: String, strain: Double) -> WorkoutRow {
        WorkoutRow(startTs: evening, endTs: evening + 2_700, sport: "Running", source: source, durationS: 2_700,
                   energyKcal: nil, avgHr: 150, maxHr: 172, strain: strain, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
    }

    // d) Unconfirmed: a detected row (computed "-noop" source) leaves the day where its heart rate put it.
    func testUnconfirmedDetectedActivityAddsNothing() {
        let held = IntelligenceEngine.heldUpByWorkouts(daily(strain: 30), workouts: [row(source: "my-whoop-noop", strain: 60)],
                                                       tzOffsetSeconds: 0, method: .edwards)
        XCTAssertEqual(held.strain, 30)
    }

    // d) Confirmed: the same session as a manual row holds the day up.
    func testConfirmedActivityCounts() {
        let held = IntelligenceEngine.heldUpByWorkouts(daily(strain: 30), workouts: [row(source: "manual", strain: 60)],
                                                       tzOffsetSeconds: 0, method: .edwards)
        XCTAssertGreaterThan(held.strain ?? 0, 30)
        XCTAssertGreaterThanOrEqual(held.strain ?? 0, 60, "a day never reads below its hardest session")
    }

    // e) Discarded: no row is left, but the effort is in the day's own heart-rate value.
    func testDiscardedActivityEffortStillCountsInTheDay() {
        func hour(_ start: Int, bpm: Int) -> [HRSample] { (0..<3_600).map { HRSample(ts: start + $0, bpm: bpm) } }
        let calm = (0..<14).flatMap { hour(1_794_283_200 + $0 * 3_600, bpm: 64) }
        let withEffort = calm + hour(evening, bpm: 158)
        let base = DayStrainScorer.auraDayValue(calm, maxHR: 190, restingHR: 58) ?? 0
        let effort = DayStrainScorer.auraDayValue(withEffort, maxHR: 190, restingHR: 58) ?? 0
        XCTAssertGreaterThan(effort, base)
        let held = IntelligenceEngine.heldUpByWorkouts(daily(strain: effort), workouts: [], tzOffsetSeconds: 0, method: .edwards)
        XCTAssertEqual(held.strain, effort)
    }
}
