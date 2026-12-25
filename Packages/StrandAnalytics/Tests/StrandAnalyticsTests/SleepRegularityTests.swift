import XCTest
@testable import StrandAnalytics
import WhoopStore

/// The property that matters: SRI measures WHEN you sleep, not how long. Every test here is built so
/// the duration proxy it replaces would answer differently.
final class SleepRegularityTests: XCTestCase {

    /// A UTC midnight to build clean days on.
    private let epochDay = 1_754_006_400   // 2026-08-01 00:00:00 UTC

    /// `nights` sessions, each starting `startHour` into its day and lasting `hours`.
    private func nights(_ count: Int, startHour: Double, hours: Double) -> [(start: Int, end: Int)] {
        (0..<count).map { day in
            let start = epochDay + day * 86_400 + Int(startHour * 3_600)
            return (start: start, end: start + Int(hours * 3_600))
        }
    }

    // MARK: The case the duration proxy cannot see

    func testAPerfectlyRepeatingScheduleScoresAtTheTop() {
        let sri = SleepRegularity.index(sessions: nights(14, startHour: 23, hours: 7.5))
        XCTAssertNotNil(sri)
        XCTAssertGreaterThan(sri ?? 0, 95, "an identical schedule every night is maximally regular")
    }

    /// The headline case. Identical durations every night, so `1 − CV` reports perfect regularity —
    /// but half the nights start five hours later, which is what regularity actually means.
    func testShiftedWeekendsScoreLowerEvenWithIdenticalDurations() {
        var mixed: [(start: Int, end: Int)] = []
        for day in 0..<14 {
            let startHour: Double = (day % 7 >= 5) ? 4 : 23   // two "weekend" nights in seven
            let start = epochDay + day * 86_400 + Int(startHour * 3_600)
            mixed.append((start: start, end: start + Int(7.5 * 3_600)))
        }

        let durations = Array(repeating: 7.5, count: 14)
        let proxy = VitalityEngine.sleepConsistency(nightlyHours: durations)
        XCTAssertEqual(proxy ?? 0, 1.0, accuracy: 1e-9,
                       "the duration proxy sees perfect regularity here — that is the flaw")

        let regular = SleepRegularity.index(sessions: nights(14, startHour: 23, hours: 7.5)) ?? 0
        let shifted = SleepRegularity.index(sessions: mixed) ?? 0
        XCTAssertLessThan(shifted, regular,
                          "a five-hour weekend shift must read as less regular than a fixed schedule")
    }

    /// And the converse: varying duration while keeping the same bedtime is only mildly irregular,
    /// where the duration proxy would punish it hard.
    func testVaryingDurationAtAFixedBedtimeStaysFairlyRegular() {
        var varied: [(start: Int, end: Int)] = []
        for day in 0..<14 {
            let start = epochDay + day * 86_400 + 23 * 3_600
            let hours = day.isMultiple(of: 2) ? 6.0 : 9.0
            varied.append((start: start, end: start + Int(hours * 3_600)))
        }
        XCTAssertGreaterThan(SleepRegularity.index(sessions: varied) ?? 0, 70)
    }

    // MARK: Gates

    func testTooFewDaysProducesNoIndexRatherThanAGuess() {
        XCTAssertNil(SleepRegularity.index(sessions: nights(3, startHour: 23, hours: 7.5)))
        XCTAssertNil(SleepRegularity.index(sessions: []))
    }

    func testAZeroLengthSessionIsIgnored() {
        var sessions = nights(14, startHour: 23, hours: 7.5)
        sessions.append((start: epochDay, end: epochDay))
        XCTAssertNotNil(SleepRegularity.index(sessions: sessions))
    }

    /// A split night must count as one stretch of sleep, not two — otherwise the union is wrong and
    /// so is every comparison downstream.
    func testOverlappingSessionsAreUnionedNotDoubleCounted() {
        var split = nights(14, startHour: 23, hours: 7.5)
        // Add a fragment that overlaps night 3 entirely.
        let third = split[3]
        split.append((start: third.start + 1_800, end: third.end - 1_800))
        let withFragment = SleepRegularity.index(sessions: split) ?? 0
        let without = SleepRegularity.index(sessions: nights(14, startHour: 23, hours: 7.5)) ?? 0
        XCTAssertEqual(withFragment, without, accuracy: 0.5,
                       "a contained fragment adds no new asleep minutes and must not move the index")
    }

    // MARK: Scale

    func testConsistencyIsTheZeroToOneScaleVitalityExpects() {
        let sessions = nights(14, startHour: 23, hours: 7.5)
        let index = SleepRegularity.index(sessions: sessions) ?? 0
        let consistency = SleepRegularity.consistency(sessions: sessions) ?? 0
        XCTAssertEqual(consistency, index / 100, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(consistency, 1)
        XCTAssertGreaterThanOrEqual(consistency, 0)
    }

    /// An anti-correlated rhythm clamps at 0 rather than going negative — there is nothing below
    /// "maximally irregular" worth distinguishing on a 0…1 input.
    func testAnAntiCorrelatedRhythmClampsToZero() {
        var flipping: [(start: Int, end: Int)] = []
        for day in 0..<14 where day.isMultiple(of: 2) {
            // Sleep the whole of every other day, awake through the ones between.
            let start = epochDay + day * 86_400
            flipping.append((start: start, end: start + 86_400))
        }
        let index = SleepRegularity.index(sessions: flipping) ?? 0
        XCTAssertLessThan(index, 0, "alternating whole days is anti-correlated at 24 h")
        XCTAssertEqual(SleepRegularity.consistency(sessions: flipping) ?? -1, 0)
    }

    // MARK: Recorded days only

    func testObservedIndexIgnoresDaysWithNoRecord() throws {
        var withGap = nights(14, startHour: 23, hours: 7.5)
        withGap.removeSubrange(6..<9)
        let observed = try XCTUnwrap(SleepRegularity.observedIndex(sessions: withGap))
        XCTAssertGreaterThan(observed, 99, "a schedule identical on every recorded day stays at the top")
        XCTAssertLessThan(try XCTUnwrap(SleepRegularity.index(sessions: withGap)), observed - 5,
                          "the plain index reads the missing nights as awake, which is the case this avoids")
    }

    func testObservedIndexMatchesTheHandCountForAnAlternatingShift() throws {
        let shifted = (0..<15).map { day -> (start: Int, end: Int) in
            let start = epochDay + day * 86_400 + (day.isMultiple(of: 2) ? 0 : 7_200)
            return (start: start, end: start + 7 * 3_600)
        }
        // Each day pair disagrees for 2 h at each end: 240 of 1440 minutes.
        XCTAssertEqual(try XCTUnwrap(SleepRegularity.observedIndex(sessions: shifted)),
                       100 * (2 * (1 - 240.0 / 1440) - 1), accuracy: 1.5)
    }

    func testObservedIndexNeedsSixRecordedPairs() {
        XCTAssertNil(SleepRegularity.observedIndex(sessions: nights(6, startHour: 23, hours: 7.5)))
        XCTAssertNil(SleepRegularity.observedIndex(sessions: []))
        XCTAssertNotNil(SleepRegularity.observedIndex(sessions: nights(9, startHour: 23, hours: 7.5)))
    }

    // MARK: The shown score

    func testShownScoreUsesPersonalNeedAndRegularity() throws {
        let d = DailyMetric(day: "2026-06-12", totalSleepMin: 420, efficiency: 0.9, deepMin: 80,
                            remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                            recovery: nil, strain: nil, exerciseCount: nil)
        let before = AnalyticsEngine.Rest.personal
        defer { AnalyticsEngine.Rest.personal = before }
        AnalyticsEngine.Rest.personal = nil
        let generic: Double = try XCTUnwrap(AnalyticsEngine.Rest.composite(daily: d))
        let cold: Double = try XCTUnwrap(AnalyticsEngine.Rest.shownComposite(daily: d))
        XCTAssertEqual(cold, generic)
        AnalyticsEngine.Rest.personal = .init(needHours: 7, consistency: 0.8)
        let shown: Double = try XCTUnwrap(AnalyticsEngine.Rest.shownComposite(daily: d))
        // 7 h against a 7 h need instead of 8 h (+6.25) and regularity 0.8 instead of 0.5 (+6 at weight 0.20).
        XCTAssertEqual(shown - generic, 12.25, accuracy: 0.02)
    }

    /// The fallback chain the shown score reads regularity through: the night's own value, else the latest
    /// whole-pass value, else neutral 0.5.
    func testShownScoreRegularityFallsBackToThePassValueThenNeutral() throws {
        let d = DailyMetric(day: "2026-06-12", totalSleepMin: 420, efficiency: 0.9, deepMin: 80,
                            remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                            recovery: nil, strain: nil, exerciseCount: nil)
        let before = AnalyticsEngine.Rest.personal
        defer { AnalyticsEngine.Rest.personal = before }
        AnalyticsEngine.Rest.personal = .init(needHours: 8, consistency: 0.6, nightConsistencyByDay: [d.day: 0.9])
        let night = try XCTUnwrap(AnalyticsEngine.Rest.shownComposite(daily: d))
        AnalyticsEngine.Rest.personal = .init(needHours: 8, consistency: 0.6, nightConsistencyByDay: ["2026-06-11": 0.9])
        let pass = try XCTUnwrap(AnalyticsEngine.Rest.shownComposite(daily: d))
        AnalyticsEngine.Rest.personal = .init(needHours: 8, consistency: nil)
        let neutral = try XCTUnwrap(AnalyticsEngine.Rest.shownComposite(daily: d))
        XCTAssertEqual(night - pass, 20 * (0.9 - 0.6), accuracy: 0.02)
        XCTAssertEqual(pass - neutral, 20 * (0.6 - 0.5), accuracy: 0.02)
    }

    // MARK: The score's short window

    func testScoreReadsTheLastFourDays() throws {
        // Ten nights at 23:00, then four at 07:00: the 14-day index carries the shift, the score's four
        // days see only the shifted nights, which agree with each other.
        let early = nights(10, startHour: 23, hours: 7.5)
        let late = (10..<14).map { day -> (start: Int, end: Int) in
            let start = epochDay + day * 86_400 + 31 * 3_600
            return (start: start, end: start + Int(7.5 * 3_600))
        }
        let all = early + late
        let through = all.last!.end
        let score = try XCTUnwrap(SleepRegularity.scoreConsistency(sessions: all, through: through))
        XCTAssertEqual(score, try XCTUnwrap(SleepRegularity.observedConsistency(
            sessions: all, through: through, windowDays: 4, minimumPairs: 2)))
        XCTAssertNotEqual(score, try XCTUnwrap(SleepRegularity.observedConsistency(sessions: all, through: through)),
                          accuracy: 0.05, "the short window answers for this week, not for the fortnight")
        XCTAssertEqual(SleepRegularity.scoreWindowDays, 4)
        XCTAssertEqual(SleepRegularity.scoreMinimumPairs, 2)
    }

    func testScoreNeedsTwoRecordedPairsInTheShortWindow() throws {
        // Three nights in a row fill two of the window's three pairs: the short window is used.
        let three = nights(3, startHour: 23, hours: 7.5)
        XCTAssertNotNil(SleepRegularity.observedConsistency(sessions: three, windowDays: 4, minimumPairs: 2))
        // A missing night in the middle leaves one pair: the 14-day index answers instead.
        var gap = nights(14, startHour: 23, hours: 7.5)
        gap.remove(at: 12)
        let through = gap.last!.end
        XCTAssertNil(SleepRegularity.observedConsistency(sessions: gap, through: through, windowDays: 4, minimumPairs: 2))
        let fallback = try XCTUnwrap(SleepRegularity.observedConsistency(sessions: gap, through: through))
        XCTAssertEqual(SleepRegularity.scoreConsistency(sessions: gap, through: through), fallback)
    }

    func testScoreRegularityIsNilWhenNeitherWindowHoldsEnoughNights() {
        let two = nights(2, startHour: 23, hours: 7.5)
        XCTAssertNil(SleepRegularity.scoreConsistency(sessions: two, through: two.last!.end))
        XCTAssertNil(SleepRegularity.scoreConsistency(sessions: [], through: epochDay))
    }

    // MARK: Day by day

    func testEachDayReadsOnlyTheSleepThatHadEndedByThen() {
        // Ten regular nights, then four chaotic ones: the day before the chaos still reads as regular.
        let calm = nights(10, startHour: 23, hours: 7.5)
        let chaos = (10..<14).map { day -> (start: Int, end: Int) in
            let start = epochDay + day * 86_400 + (day.isMultiple(of: 2) ? 3 : 19) * 3_600
            return (start: start, end: start + 4 * 3_600)
        }
        let all = calm + chaos
        let beforeChaos = calm.last!.end + 3_600
        let then = SleepRegularity.observedConsistency(sessions: all, through: beforeChaos)
        let now = SleepRegularity.observedConsistency(sessions: all)
        XCTAssertNotNil(then)
        XCTAssertGreaterThan(then ?? 0, now ?? 1, "later chaos must not reach back into an earlier day")
    }

    func testDayEndIsTheLocalMidnightAfterTheDay() {
        // 2025-08-01 in UTC+3 ends at 2025-08-01 21:00 UTC.
        XCTAssertEqual(SleepRegularity.dayEnd("2025-08-01", offsetSec: 3 * 3_600), epochDay + 21 * 3_600)
        XCTAssertNil(SleepRegularity.dayEnd("not a day", offsetSec: 0))
    }
}
