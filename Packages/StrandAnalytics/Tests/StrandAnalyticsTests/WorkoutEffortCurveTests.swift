import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The fitted workout curve: its weights and map, that only workouts use it, and that a day never reads
/// below its hardest workout.
final class WorkoutEffortCurveTests: XCTestCase {
    private func hour(atPctHRR x: Double, minutes: Int = 60) -> [HRSample] {
        let bpm = Int((60 + (190 - 60) * x / 100).rounded())
        return (0..<(minutes * 60)).map { HRSample(ts: 1_000 + $0, bpm: bpm) }
    }

    func testWeightIsOneAtTheReferenceAndFadesBelowTheFloor() {
        XCTAssertEqual(StrainScorer.effortWeight(pctHRR: 55), 1, accuracy: 1e-3)
        XCTAssertLessThan(StrainScorer.effortWeight(pctHRR: 5), 0.01)
    }

    func testMapStaysBelowTwentyOneAndInvertsNothingAtZero() {
        XCTAssertEqual(StrainScorer.effortScore21(load: 0), 0)
        XCTAssertLessThan(StrainScorer.effortScore21(load: 1e12), 21)
        XCTAssertLessThan(StrainScorer.effortValue(load: 1e12), 100)
    }

    func testHourAtZoneFourMatchesTheFittedExample() throws {
        // DX's own example: one hour in zone 4 is 17.5 on the 0-21 axis.
        let value = try XCTUnwrap(StrainScorer.strain(hour(atPctHRR: 85), maxHR: 190, restingHR: 60, method: .curve))
        XCTAssertEqual(value / 100 * 21, 17.5, accuracy: 0.2)
    }

    func testWorkoutMethodReplacesOnlyEdwards() {
        XCTAssertEqual(StrainScorer.Method.edwards.forWorkout, .curve)
        XCTAssertEqual(StrainScorer.Method.banister.forWorkout, .banister)
    }

    func testDayNeverReadsBelowItsWorkout() {
        XCTAssertEqual(DayStrainScorer.atLeast(20, workouts: [35, nil]), 35)
        XCTAssertEqual(DayStrainScorer.atLeast(50, workouts: [35]), 50)
        XCTAssertEqual(DayStrainScorer.atLeast(nil, workouts: [35]), 35)
        XCTAssertNil(DayStrainScorer.atLeast(nil, workouts: [nil]))
    }
}
