import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Swims, rides and rows leave the day's steps: the catalogue names them and turns their sessions into spans.
final class NoFootfallStepSpansTests: XCTestCase {
    private func row(_ sport: String, _ start: Int, _ end: Int) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: "test", durationS: Double(end - start), energyKcal: nil,
                   avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
    }

    func testRidesSwimsAndRowsAreWithoutFootfallsAndRunsAreNot() {
        for s in ["Cycling", "cycling", " Pool swim ", "Row machine", "Swimming", "Indoor Bike"] {
            XCTAssertTrue(WorkoutCatalog.isNoFootfall(s), s)
        }
        for s in ["Running", "Walking", "Tennis", "Strength", "Skiing", "Swim Bike Run"] {
            XCTAssertFalse(WorkoutCatalog.isNoFootfall(s), s)
        }
    }

    func testSpansCoverOnlyNoFootfallSessionsWithALength() {
        let spans = WorkoutCatalog.stepExclusionSpans([row("Cycling", 100, 200), row("Running", 300, 400), row("Pool swim", 500, 500)])
        XCTAssertEqual(spans, [100 ..< 200])
    }

    func testADaySeesTheSpansItsReadWindowReaches() {
        let day = 1_000_000
        let spans = [day - 2 * 86_400 ..< day - 2 * 86_400 + 60, day + 3600 ..< day + 7200, day + 3 * 86_400 ..< day + 3 * 86_400 + 60]
        XCTAssertEqual(IntelligenceEngine.daySpans(spans, dayStart: day), [day + 3600 ..< day + 7200])
    }
}
