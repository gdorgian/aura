import XCTest
@testable import StrandAnalytics

final class EveningPlanTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func plan(alarm: Date? = nil, need: Double = 480, latency: Double? = nil, advice: Int? = nil, now: Date) -> EveningPlan.LightsOut? {
        EveningPlan.lightsOut(alarm: alarm, needMin: need, latencyMin: latency, adviceMinute: advice, now: now, calendar: cal)
    }

    func testTheAlarmWinsOverTheAdvice() {
        let l = plan(alarm: at(23, 7), latency: 15, advice: 22 * 60, now: at(22, 20))
        XCTAssertEqual(l, .init(at: at(22, 22, 45), needMin: 480, lights: true, alarm: at(23, 7)))
    }

    func testNoAlarmUsesTheAdvice() {
        XCTAssertEqual(plan(latency: 15, advice: 23 * 60 + 15, now: at(22, 20)),
                       .init(at: at(22, 23, 15), needMin: 480, lights: false, alarm: nil), "the tile's own time, latency not added")
        XCTAssertNil(plan(now: at(22, 20)), "no nights yet: nothing to say")
        XCTAssertNil(plan(need: 0, advice: 23 * 60, now: at(22, 20)))
    }

    func testAnAlarmMoreThanADayOffUsesTheAdvice() {
        XCTAssertEqual(plan(alarm: at(24, 7), advice: 23 * 60, now: at(22, 20))?.at, at(22, 23))
    }

    func testABedtimePastMidnightBelongsToTheEveningBefore() {
        XCTAssertEqual(plan(advice: 30, now: at(22, 22))?.at, at(23, 0, 30))
        XCTAssertEqual(plan(advice: 30, now: at(23, 1))?.at, at(23, 0, 30), "just passed")
        XCTAssertEqual(plan(advice: 23 * 60, now: at(23, 0, 20))?.at, at(22, 23), "just passed, over midnight")
        XCTAssertEqual(plan(advice: 23 * 60, now: at(23, 9))?.at, at(23, 23))
    }

    func testTheCountdownIsForTheEveningAndNeverNegative() {
        let bed = at(22, 23)
        XCTAssertNil(EveningPlan.countdown(to: bed, now: at(22, 19, 59)))
        XCTAssertEqual(EveningPlan.countdown(to: bed, now: at(22, 20)), .left(minutes: 180))
        XCTAssertEqual(EveningPlan.countdown(to: bed, now: bed.addingTimeInterval(-61)), .left(minutes: 2))
        XCTAssertEqual(EveningPlan.countdown(to: bed, now: bed.addingTimeInterval(-1)), .left(minutes: 1))
        XCTAssertEqual(EveningPlan.countdown(to: bed, now: bed), .now)
        XCTAssertEqual(EveningPlan.countdown(to: bed, now: at(23, 0, 59)), .now)
        XCTAssertNil(EveningPlan.countdown(to: bed, now: at(23, 1)))
    }

    // MARK: One bedtime for every page

    private func night(advice: Int? = 23 * 60, planned: DateInterval? = nil) -> EveningPlan.Night {
        .init(needMin: 480, adviceMinute: advice, wokeAt: at(22, 7), planned: planned)
    }

    func testTheNightFollowsTheAlarmAsItIsSetMovedAndTurnedOff() {
        let now = at(22, 20)
        XCTAssertEqual(night().tonight(alarm: nil, now: now, calendar: cal)?.at, at(22, 23))
        XCTAssertEqual(night().tonight(alarm: at(23, 6), now: now, calendar: cal)?.at, at(22, 22))
        XCTAssertEqual(night().tonight(alarm: at(23, 8, 30), now: now, calendar: cal)?.at, at(23, 0, 30))
        let off = night().tonight(alarm: nil, now: now, calendar: cal)
        XCTAssertEqual(off?.at, at(22, 23))
        XCTAssertNil(off?.alarm)
    }

    func testADaytimeAlarmSetsNoBedtime() {
        let l = night().tonight(alarm: at(22, 15), now: at(22, 9), calendar: cal)
        XCTAssertEqual(l?.at, at(22, 23), "eight hours before 15:00 is 07:00, when this day began")
        XCTAssertNil(l?.alarm)
        XCTAssertNotNil(night().tonight(alarm: at(23, 0), now: at(22, 12), calendar: cal)?.alarm, "a night shift's early evening bed counts")
    }

    func testAnAlarmBeforeTheFirstNightStillCounts() {
        let first = EveningPlan.Night(needMin: 480, adviceMinute: nil, wokeAt: nil)
        XCTAssertEqual(first.tonight(alarm: at(23, 7), now: at(22, 20), calendar: cal)?.at, at(22, 23))
        XCTAssertNil(first.tonight(alarm: nil, now: at(22, 20), calendar: cal))
    }

    func testTheJetLagPlansOwnAlarmKeepsItsBedtime() {
        let planned = DateInterval(start: at(22, 21), end: at(23, 4, 30))
        XCTAssertEqual(night(planned: planned).tonight(alarm: at(23, 4, 30), now: at(22, 18), calendar: cal)?.at, at(22, 21))
        XCTAssertEqual(night(planned: planned).tonight(alarm: at(23, 7), now: at(22, 18), calendar: cal)?.at, at(22, 23),
                       "an alarm of the person's own counts back")
    }

    func testTheTimeOfDayCardsTakeTheAlarmsBedtime() {
        func bed(_ tonight: Date?) -> Date {
            DayCardTiming.Person(now: at(22, 20), nights: [(at(21, 23), at(22, 7))], bedtime: 23 * 60, wake: 7 * 60,
                                 tonight: tonight, calendar: cal).bed
        }
        XCTAssertEqual(bed(nil), at(22, 23))
        XCTAssertEqual(bed(at(22, 22)), at(22, 22))
    }

    // MARK: What an alarm costs

    func testAnAlarmTwoHoursEarlyCostsTwoHours() {
        let n = night(), evening = at(22, 20)
        XCTAssertEqual(n.cost(alarm: at(23, 5), now: evening, calendar: cal), .init(minutes: 120, bed: at(22, 23), free: at(22, 21)))
        XCTAssertNil(n.cost(alarm: at(23, 7), now: evening, calendar: cal), "the usual wake costs nothing")
        XCTAssertNil(n.cost(alarm: at(23, 6, 55), now: evening, calendar: cal), "five minutes are not worth a line")
        XCTAssertNil(n.cost(alarm: at(23, 9), now: evening, calendar: cal))
    }

    func testPastBedtimeTheCostRunsFromNow() {
        XCTAssertEqual(night().cost(alarm: at(23, 7), now: at(23, 1), calendar: cal), .init(minutes: 120, bed: nil, free: at(22, 23)))
        XCTAssertEqual(night().cost(alarm: at(23, 7), now: at(23, 3), calendar: cal)?.minutes, 240)
    }

    func testNoCostForADaytimeAlarmThePlansOwnOrANewUser() {
        XCTAssertNil(night().cost(alarm: at(22, 15), now: at(22, 9), calendar: cal))
        let planned = DateInterval(start: at(22, 21), end: at(23, 4, 30))
        XCTAssertNil(night(planned: planned).cost(alarm: at(23, 4, 30), now: at(22, 18), calendar: cal))
        XCTAssertNil(night(advice: nil).cost(alarm: at(23, 5), now: at(22, 20), calendar: cal))
    }
}
