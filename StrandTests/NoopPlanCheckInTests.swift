import XCTest
@testable import NOOP_Staging

/// The Get younger plan's two daily check-ins: when they come, and where the forecast says the plan ends.
final class NoopPlanCheckInTests: XCTestCase {
    private let cal = Calendar.current
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        var c = DateComponents(); c.year = 2026; c.month = 3; c.day = 10; c.hour = hour; c.minute = minute
        return cal.date(from: c)!
    }

    func testTheMorningCardComesTwoHoursAfterWakingAndTheEveningOneTakesOver() {
        let woke = at(7)
        XCTAssertFalse(NoopPlanCheckIn.morningDue(now: at(8, 30), wokeAt: woke, bedtimeMinute: 23 * 60, calendar: cal))
        XCTAssertTrue(NoopPlanCheckIn.morningDue(now: at(9), wokeAt: woke, bedtimeMinute: 23 * 60, calendar: cal))
        XCTAssertTrue(NoopPlanCheckIn.morningDue(now: at(16), wokeAt: woke, bedtimeMinute: 23 * 60, calendar: cal))
        XCTAssertFalse(NoopPlanCheckIn.morningDue(now: at(21, 45), wokeAt: woke, bedtimeMinute: 23 * 60, calendar: cal),
                       "before bed the evening card asks instead")
        XCTAssertFalse(NoopPlanCheckIn.morningDue(now: at(9), wokeAt: nil, bedtimeMinute: 23 * 60, calendar: cal))
        XCTAssertTrue(NoopPlanCheckIn.morningDue(now: at(10), wokeAt: nil, bedtimeMinute: 23 * 60, calendar: cal),
                      "no night seen: from 10 am")
    }

    func testNoForecastInTheFirstWeek() {
        let t = NoopPlanCheckIn.Target(progress: 0.2, weeksIn: 0.5, totalWeeks: 4, worth: 1)
        XCTAssertNil(NoopPlanCheckIn.forecast([t]))
        XCTAssertTrue(NoopPlanCheckIn.forecastLine(nil).contains("week 2"))
    }

    func testTheForecastFollowsEachTargetsOwnRateWeightedByWhatItIsWorth() {
        // Half way at half time ends on target; a tenth at half time ends at a fifth.
        let onPace = NoopPlanCheckIn.Target(progress: 0.5, weeksIn: 2, totalWeeks: 4, worth: 1.5)
        let behind = NoopPlanCheckIn.Target(progress: 0.1, weeksIn: 2, totalWeeks: 4, worth: 0.5)
        let f = try! XCTUnwrap(NoopPlanCheckIn.forecast([onPace, behind]))
        XCTAssertEqual(f.yearsFull, 2, accuracy: 1e-9)
        XCTAssertEqual(f.yearsOff, 1.5 + 0.5 * 0.2, accuracy: 1e-9)
        XCTAssertEqual(f.share, 0.8, accuracy: 1e-9)
        XCTAssertTrue(NoopPlanCheckIn.forecastLine(f).contains("80%"))
    }

    func testAFastTargetCountsOnlyItsWholeAndAReachedOneIsDone() {
        let fast = NoopPlanCheckIn.Target(progress: 0.9, weeksIn: 1, totalWeeks: 6, worth: 1)
        let reached = NoopPlanCheckIn.Target(progress: 1, weeksIn: 1, totalWeeks: 6, worth: 1)
        let f = try! XCTUnwrap(NoopPlanCheckIn.forecast([fast, reached]))
        XCTAssertEqual(f.share, 1, accuracy: 1e-9)
        XCTAssertTrue(NoopPlanCheckIn.forecastLine(f).contains("whole plan"))
    }
}
