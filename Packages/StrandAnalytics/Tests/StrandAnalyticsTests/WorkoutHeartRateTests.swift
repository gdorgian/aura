import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// One rule for the heart rate of a workout its source brought without the strap's (2026-11-13).
final class WorkoutHeartRateTests: XCTestCase {
    private let start = 1_800_000_000
    private var end: Int { start + 30 * 60 }   // a 30-minute session

    /// One sample a second from `from` to `to` (seconds into the session) at `bpm`.
    private func trace(_ from: Int, _ to: Int, bpm: Int = 140) -> [HRSample] {
        (from..<to).map { HRSample(ts: start + $0, bpm: bpm) }
    }

    func testCoverageCountsMinutesWithAReading() {
        XCTAssertEqual(WorkoutHeartRate.coverage(trace(0, 1800), start: start, end: end), 1, accuracy: 1e-9)
        XCTAssertEqual(WorkoutHeartRate.coverage(trace(0, 900), start: start, end: end), 0.5, accuracy: 1e-9)
        let everyMinute = (0..<30).map { HRSample(ts: start + $0 * 60, bpm: 130) }
        XCTAssertEqual(WorkoutHeartRate.coverage(everyMinute, start: start, end: end), 1, accuracy: 1e-9,
                       "a watch's one value a minute covers its minutes")
    }

    func testTheStrapAnswersWhenItCoversThenTheWatchNeverBoth() {
        let strap = trace(0, 1800, bpm: 150), watch = trace(0, 1800, bpm: 120)
        XCTAssertEqual(WorkoutHeartRate.choose(strap: strap, watch: watch, start: start, end: end)?.origin, .strap)
        let halfStrap = trace(0, 900, bpm: 150)
        let chosen = WorkoutHeartRate.choose(strap: halfStrap, watch: watch, start: start, end: end)
        XCTAssertEqual(chosen?.origin, .watch, "a strap off half the session does not answer it")
        XCTAssertEqual(Set(chosen?.samples.map(\.bpm) ?? []), [120], "the watch's beats alone, not a mix")
        XCTAssertNil(WorkoutHeartRate.choose(strap: halfStrap, watch: trace(0, 600), start: start, end: end))
    }

    func testRestingRateIsTheDaysOwnOrTheNearestWithinThreeDays() {
        let byDay = ["2026-11-10": 52.0, "2026-11-14": 58.0]
        XCTAssertEqual(WorkoutHeartRate.restingRate(day: "2026-11-10", byDay: byDay), 52)
        XCTAssertEqual(WorkoutHeartRate.restingRate(day: "2026-11-11", byDay: byDay), 52, "one day off")
        XCTAssertEqual(WorkoutHeartRate.restingRate(day: "2026-11-12", byDay: byDay), 52, "tie: the earlier day")
        XCTAssertEqual(WorkoutHeartRate.restingRate(day: "2026-11-13", byDay: byDay), 58)
        XCTAssertNil(WorkoutHeartRate.restingRate(day: "2026-11-20", byDay: byDay), "never older than 3 days")
    }

    func testEffortNeedsTheDaysRestingRateAndUsesTheWorkoutMethod() throws {
        let strap = trace(0, 1800, bpm: 150)
        let none = try XCTUnwrap(WorkoutHeartRate.read(strap: strap, watch: [], start: start, end: end, resting: nil,
                                                       maxHR: 190, method: .edwards, sex: "male"))
        XCTAssertNil(none.effort, "no resting rate: no Effort, never a default")
        XCTAssertEqual(none.avg, 150); XCTAssertEqual(none.peak, 150); XCTAssertEqual(none.origin, .strap)
        let scored = try XCTUnwrap(WorkoutHeartRate.read(strap: strap, watch: [], start: start, end: end, resting: 55,
                                                         maxHR: 190, method: .edwards, sex: "male"))
        XCTAssertEqual(scored.effort, StrainScorer.strain(strap, maxHR: 190, restingHR: 55, method: .curve, sex: "male"),
                       "a live session's method: the fitted curve in place of Edwards")
        let lowerResting = try XCTUnwrap(WorkoutHeartRate.read(strap: strap, watch: [], start: start, end: end,
                                                               resting: 45, maxHR: 190, method: .edwards, sex: "male"))
        XCTAssertNotEqual(lowerResting.effort, scored.effort, "the day's resting rate matters")
    }
}
