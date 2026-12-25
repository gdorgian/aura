import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The learned sleep need, regularity and usual mid-sleep time move at every midnight. The rescore keeps a past
/// day's scan across that move, so a kept day must equal a new score of the same day: every field, apart from
/// the sleep score and Recovery, which the rescore works out again for each night and never reads from the scan.
final class AnalyzeDayLearnedHabitsTests: XCTestCase {

    private let dayKey = "2026-01-15"
    private let midnight = 1_768_435_200   // 2026-01-15 00:00 UTC

    private struct Habits {
        var need = 8.0
        var regularity: Double? = 0.4
        var midsleep: Int? = 3 * 3_600
    }

    /// One reading every 10 s from 18:00 to 18:00: `asleep` stretches are still at 50 bpm, the rest moves at 74 or more.
    private func score(_ habits: Habits, asleep: [Range<Int>]) -> AnalyticsEngine.DayResult {
        var hr: [HRSample] = [], grav: [GravitySample] = [], rr: [RRInterval] = [], steps: [StepSample] = []
        for t in stride(from: midnight - 6 * 3_600, to: midnight + 18 * 3_600, by: 10) {
            let still = asleep.contains { $0.contains(t) }
            let wobble = Double((t &* 2_654_435_761) % 1_000) / 1_000
            hr.append(HRSample(ts: t, bpm: still ? 50 : 74 + (t / 97) % 9))
            grav.append(still ? GravitySample(ts: t, x: 0, y: 0, z: 1)
                              : GravitySample(ts: t, x: 0.35 * wobble, y: 0.3 * (1 - wobble), z: 0.8 + 0.15 * wobble))
            steps.append(StepSample(ts: t, counter: still ? 0 : t % 1_000))
            for beat in 0..<(still ? 8 : 0) {
                rr.append(RRInterval(ts: t + beat, rrMs: beat % 2 == 0 ? 1_195 : 1_205))
            }
        }
        // The two stretches come as the device's own nights, so the test does not rest on the sleep detector.
        let nights = asleep.map { span in
            SleepSession(start: span.lowerBound, end: span.upperBound, efficiency: 0.9,
                         stages: [StageSegment(start: span.lowerBound, end: span.lowerBound + 3_600, stage: "deep"),
                                  StageSegment(start: span.lowerBound + 3_600, end: span.upperBound - 1_800, stage: "light"),
                                  StageSegment(start: span.upperBound - 1_800, end: span.upperBound, stage: "wake")],
                         restingHR: 50, avgHRV: 60)
        }
        func trusted(_ value: Double, _ spread: Double) -> BaselineState {
            BaselineState(baseline: value, spread: spread, nValid: 30, nightsSinceUpdate: 1, status: .trusted)
        }
        return AnalyticsEngine.analyzeDay(
            day: dayKey, hr: hr, rr: rr, gravity: grav, steps: steps,
            profile: UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male"),
            baselines: AnalyticsEngine.ProfileBaselines(hrv: trusted(62, 8), restingHR: trusted(52, 4)),
            sleepNeedHours: habits.need, sleepConsistency: habits.regularity, habitualMidsleepSec: habits.midsleep,
            providedSleep: nights)
    }

    /// The scan as the rescore reads it.
    private func read(_ result: AnalyticsEngine.DayResult) throws -> NSDictionary {
        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        var all = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(result)) as? [String: Any])
        for key in ["restScore", "recovery", "chargeDrivers"] { all[key] = nil }
        var daily = try XCTUnwrap(all["daily"] as? [String: Any])
        daily["recovery"] = nil
        all["daily"] = daily
        return all as NSDictionary
    }

    private var night: Range<Int> { (midnight - 3_600)..<(midnight + 6 * 3_600) }        // 23:00 to 06:00
    private var daySleep: Range<Int> { (midnight + 9 * 3_600)..<(midnight + 16 * 3_600) } // 09:00 to 16:00

    func testAKeptDayEqualsANewScoreWhenTheHabitsMove() throws {
        for asleep in [[night], [night, daySleep]] {
            let kept = score(Habits(), asleep: asleep)
            XCTAssertFalse(kept.mainNightBlocks.isEmpty)
            for moved in [Habits(need: 8.7), Habits(regularity: 0.9), Habits(regularity: nil),
                          Habits(midsleep: 3 * 3_600 + 240), Habits(midsleep: nil),
                          Habits(need: 7.6, regularity: 0.7, midsleep: 2 * 3_600)] {
                let fresh = score(moved, asleep: asleep)
                XCTAssertTrue(AnalyzeRecentDayCache.mainNightStands(kept, offsetSec: 0, habitualMidsleepSec: moved.midsleep))
                XCTAssertEqual(try read(kept), try read(fresh))
            }
            // The habits do reach the day's own sleep score, so the comparison above has something to miss.
            XCTAssertNotEqual(kept.restScore, score(Habits(regularity: 0.9), asleep: asleep).restScore)
        }
    }

    func testADayWhoseMainNightWouldChangeIsNotKept() throws {
        let kept = score(Habits(), asleep: [night, daySleep])
        let shift = Habits(midsleep: 12 * 3_600 + 1_800)
        XCTAssertFalse(AnalyzeRecentDayCache.mainNightStands(kept, offsetSec: 0, habitualMidsleepSec: shift.midsleep))
        XCTAssertNotEqual(try read(kept), try read(score(shift, asleep: [night, daySleep])))
    }

    func testADayWithNoSleepIsKept() {
        let kept = AnalyticsEngine.analyzeDay(day: dayKey, hr: [], rr: [], gravity: [], steps: [],
                                              profile: UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male"))
        XCTAssertTrue(AnalyzeRecentDayCache.mainNightStands(kept, offsetSec: 0, habitualMidsleepSec: 5 * 3_600))
    }

    func testADayIsScoredAgainWhenAnInputOutsideTheStreamsMoves() {
        let end = 1_000_000
        func key(today: Bool = false, now: Int = 1_000_000 + 90_000, maxHR: Double? = 185,
                 nights: [(start: Int, end: Int)] = [(100, 200)]) -> String {
            AnalyzeRecentDayCache.outsideStreams(windowEnd: end, isToday: today, now: now, maxHR: maxHR, importedNights: nights)
        }
        XCTAssertEqual(key(), key(now: end + 10 * 86_400), "a settled day stays kept over later midnights")
        XCTAssertNotEqual(key(today: true, now: end), key(now: end), "today becomes yesterday")
        XCTAssertNotEqual(key(now: end), key(), "yesterday settles")
        XCTAssertNotEqual(key(), key(maxHR: 186))
        XCTAssertNotEqual(key(), key(maxHR: nil))
        XCTAssertNotEqual(key(), key(nights: []))
        XCTAssertNotEqual(key(), key(nights: [(100, 201)]))
    }
}
