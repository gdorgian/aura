import XCTest
import StrandFitness
@testable import NOOP_Staging

/// The year bar's arithmetic: every rule and example of the January design.
final class YearBarMathTests: XCTestCase {
    private typealias Day = YearBarDay
    private let twenty7 = 365

    private func values(_ heights: [YearBarHeight]) -> [Double] { heights.map(\.value) }

    // MARK: Days

    func testADayIsADateNotASpanOfSeconds() {
        XCTAssertEqual(Day(2027, 3, 1).ofYear, 60)
        XCTAssertEqual(Day(2028, 3, 1).ofYear, 61, "a leap year has 29 February")
        XCTAssertEqual(Day(2028, 12, 31).ofYear, 366)
        XCTAssertEqual(Day.days(inYear: 2100), 365)
        XCTAssertEqual(Day(2027, 12, 31).adding(1), Day(2028, 1, 1))
        XCTAssertEqual(Day(2028, 3, 1).adding(-1), Day(2028, 2, 29))
        XCTAssertEqual(Day(2027, 1, 1).adding(-1), Day(2026, 12, 31))
        XCTAssertEqual(Day(2028, 1, 1).number - Day(2027, 1, 1).number, 365)
        XCTAssertEqual(Day(2027, 1, 1).weekday, 4, "a Friday")
        XCTAssertEqual(Day(key: "2027-02-14"), Day(2027, 2, 14))
        XCTAssertNil(Day(key: "2027-02-29"))
        XCTAssertEqual(Day(2027, 2, 4).key, "2027-02-04")
    }

    func testAChangeOfClocksDoesNotMoveADay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        // 28 March 2027 has 23 hours, 31 October has 25.
        let march = try XCTUnwrap(cal.date(from: DateComponents(year: 2027, month: 3, day: 29, hour: 0, minute: 5)))
        XCTAssertEqual(Day(march, timeZone: zone), Day(2027, 3, 29))
        XCTAssertEqual(Day(march, timeZone: zone).number - Day(2027, 3, 27).number, 2)
        let late = try XCTUnwrap(cal.date(from: DateComponents(year: 2027, month: 10, day: 31, hour: 23, minute: 55)))
        XCTAssertEqual(Day(late, timeZone: zone), Day(2027, 10, 31))
        // The wearer's own date: the same moment is already the 1st further east.
        XCTAssertEqual(Day(late, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))), Day(2027, 11, 1))
    }

    // MARK: Heights

    func testTheThreeHeights() {
        // 193 full nights, the best month 24 of 30.
        XCTAssertEqual(YearBarMath.heights(last: 193, most: 292), [
            YearBarHeight(kind: .easier, value: 205, step: .month),
            YearBarHeight(kind: .you, value: 220, step: .twoWeeks),
            YearBarHeight(kind: .harder, value: 245, step: .week),
        ])
    }

    func testTheOtherGoalsOfTheDesign() {
        for (last, you) in [(148.0, 175.0), (31, 55), (142, 170), (118, 145), (96, 120)] {
            XCTAssertEqual(YearBarMath.heights(last: last, most: 365).first { $0.kind == .you }?.value, you)
        }
    }

    func testDistanceGrowsByATenth() {
        let heights = YearBarMath.distanceHeights(last: 412_000, most: 900_000, nice: { PeriodGoal.nice($0, .distance) },
                                                  step: { PeriodGoal.step($0, .distance) })
        XCTAssertEqual(values(heights), [400_000, 450_000, 475_000])
        XCTAssertEqual(heights[1].kind, .you)
        // The same as the Goals page builds.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let run = PeriodGoal.Session(start: cal.date(from: DateComponents(year: 2026, month: 6, day: 1))!, durationS: 1, distanceM: 412_000, climbM: 0, sport: "Running")
        let build = PeriodGoal.suggestions(period: .year, metric: .distance, sport: "Running", sessions: [run],
                                           now: cal.date(from: DateComponents(year: 2027, month: 1, day: 5))!, calendar: cal)?.build
        XCTAssertEqual(build, 450_000)
    }

    func testNoHeightPassesTheBestMonth() {
        XCTAssertEqual(values(YearBarMath.heights(last: 193, most: 240)), [205, 220])
        // Near the best already: hold it, at last year's own number.
        let near = YearBarMath.heights(last: 283, most: 300)
        XCTAssertEqual(near, [YearBarHeight(kind: .easier, value: 270, step: .less), YearBarHeight(kind: .hold, value: 283, step: .none),
                              YearBarHeight(kind: .harder, value: 295, step: .month)])
        XCTAssertEqual(YearBarMath.heights(last: 283, most: 285).map(\.kind), [.easier, .hold])
    }

    func testTrainingLeavesARestDayAndEasyDaysFollowHardOnes() {
        XCTAssertEqual(YearBarMath.most(.sessions, bestPace: 365), 6 * 365.0 / 7, accuracy: 0.01)
        XCTAssertEqual(YearBarMath.most(.sessions, bestPace: 200), 200)
        XCTAssertEqual(YearBarMath.most(.easyDays, bestPace: 120, hardDays: 90), 81)
        XCTAssertEqual(YearBarMath.most(.fullNights, bestPace: 292), 292)
        XCTAssertLessThanOrEqual(values(YearBarMath.heights(last: 290, most: YearBarMath.most(.sessions, bestPace: 365))).max() ?? 0, 312)
    }

    /// Trained every day last year: the bar comes down to six a week, and does not say "the same as last year".
    func testAYearPastTheMostComesDownToIt() {
        let heights = YearBarMath.heights(last: 400, most: YearBarMath.most(.sessions, bestPace: 420))
        XCTAssertEqual(heights, [YearBarHeight(kind: .easier, value: 300, step: .less), YearBarHeight(kind: .you, value: 310, step: .less)])
        // A number that only rounds up past its own pace is held.
        XCTAssertEqual(YearBarMath.heights(last: 225, most: 223.7).last, YearBarHeight(kind: .hold, value: 225, step: .none))
    }

    func testAWeekHoldsSevenDays() {
        XCTAssertTrue(YearBarMath.fits(.fullNights, weekly: 7))
        XCTAssertFalse(YearBarMath.fits(.fullNights, weekly: 7.1))
        XCTAssertTrue(YearBarMath.fits(.sessions, weekly: 9))
        XCTAssertTrue(YearBarMath.fits(.distance, weekly: 20_000))
    }

    // MARK: The past year

    func testAWholeYearAndItsBestMonth() throws {
        var days: [Day: Double] = [:]
        for n in 0..<365 { days[Day(2026, 1, 1).adding(n)] = 0 }
        // 24 in June, 193 in the year.
        for n in 0..<24 { days[Day(2026, 6, 1).adding(n)] = 1 }
        for month in [1, 2, 3, 4, 5, 7, 8, 9, 10, 11, 12] { for d in 1...(month <= 4 ? 16 : 15) { days[Day(2026, month, d)] = 1 } }
        let past = try XCTUnwrap(YearBarPast(YearBarCount(days: days), year: 2026))
        XCTAssertEqual(past.total, 193)
        XCTAssertFalse(past.isPace)
        XCTAssertEqual(past.bestMonth, 5)
        XCTAssertEqual(past.bestPace, 292, accuracy: 0.01)
        XCTAssertEqual(past.gap, 24 - 193.0 / 12, accuracy: 0.01)
        XCTAssertEqual(past.measured, 365)
        XCTAssertEqual(values(YearBarMath.heights(last: past.total, most: past.bestPace)), [205, 220, 245])
    }

    func testAPartYearIsAPace() throws {
        var days: [Day: Double] = [:]
        // From 1 July: 184 days, every second one.
        for n in 0..<184 { days[Day(2026, 7, 1).adding(n)] = n % 2 == 0 ? 1 : 0 }
        let past = try XCTUnwrap(YearBarPast(YearBarCount(days: days), year: 2026))
        XCTAssertTrue(past.isPace)
        XCTAssertEqual(past.total, 182.5, accuracy: 0.01)
        XCTAssertNil(YearBarPast(YearBarCount(days: days), year: 2025))
    }

    func testTheSuggestedGoalIsTheWidestGapAndSleepWinsATie() {
        func past(_ total: Double, best: Double) -> YearBarPast {
            var months = [Double](repeating: (total - best) / 11, count: 12)
            months[5] = best
            return YearBarPast(year: 2026, total: total, months: months, measured: 365)
        }
        XCTAssertEqual(YearBarMath.suggested([.fullNights: past(193, best: 24), .sessions: past(142, best: 15)]), .fullNights)
        XCTAssertEqual(YearBarMath.suggested([.fullNights: past(193, best: 18), .sessions: past(142, best: 20)]), .sessions)
        XCTAssertEqual(YearBarMath.suggested([.fullNights: past(120, best: 20), .sessions: past(120, best: 20)]), .fullNights)
        XCTAssertNil(YearBarMath.suggested([.distance: past(400_000, best: 90_000), .activeHours: past(118, best: 40)]), "never the suggestion")
        XCTAssertNil(YearBarMath.suggested([.fullNights: past(0, best: 0)]))
    }

    // MARK: How much data

    func testTheThreeBeginnings() {
        XCTAssertEqual(YearBarMath.tier(lastYear: 90, soFar: 0), .year)
        XCTAssertEqual(YearBarMath.tier(lastYear: 89, soFar: 16), .week)
        XCTAssertEqual(YearBarMath.tier(lastYear: 0, soFar: 5), .week)
        XCTAssertEqual(YearBarMath.tier(lastYear: 0, soFar: 4), .direction)
    }

    func testTheWeeklyBar() {
        let average = YearBarMath.week(total: 4, measured: 7)
        XCTAssertEqual(average, 4)
        XCTAssertEqual(values(YearBarMath.weekHeights(.fullNights, average: average)), [3, 4, 5])
        XCTAssertEqual(YearBarMath.weekHeights(.fullNights, average: 0).map(\.kind), [.you, .harder], "no easier under 1")
        XCTAssertEqual(values(YearBarMath.weekHeights(.fullNights, average: 7)), [5, 6, 7])
        XCTAssertEqual(values(YearBarMath.weekHeights(.sessions, average: 7)), [5, 6], "a rest day always fits")
        XCTAssertEqual(YearBarMath.week(total: 0, measured: 0), 0)
    }

    // MARK: The first number

    func testTheFirstNumberComesOnAFirst() {
        func first(_ day: Day, measured: Int) -> Day { YearBarMath.firstNumber(locked: day, today: day, measured: measured) }
        XCTAssertEqual(first(Day(2027, 1, 8), measured: 7), Day(2027, 2, 1))
        XCTAssertEqual(first(Day(2027, 1, 1), measured: 60), Day(2027, 2, 1), "February at the earliest")
        XCTAssertEqual(first(Day(2027, 1, 12), measured: 0), Day(2027, 2, 1))
        XCTAssertEqual(first(Day(2027, 1, 13), measured: 0), Day(2027, 3, 1))
        XCTAssertEqual(first(Day(2027, 1, 29), measured: 0), Day(2027, 3, 1))
        // The strap stayed off: the date moves on.
        XCTAssertEqual(YearBarMath.firstNumber(locked: Day(2027, 1, 8), today: Day(2027, 1, 31), measured: 9), Day(2027, 3, 1))
        XCTAssertEqual(YearBarMath.firstNumber(locked: Day(2027, 1, 8), today: Day(2027, 2, 1), measured: 9), Day(2027, 3, 1))
    }

    func testTheNumberCameOnTheFirstWithTwentyDaysBehindIt() {
        let locked = Day(2027, 1, 29)
        let every: (Day) -> Int = { max(0, $0.number - locked.number) }
        XCTAssertNil(YearBarMath.numberCame(locked: locked, today: Day(2027, 2, 28), measured: every))
        XCTAssertEqual(YearBarMath.numberCame(locked: locked, today: Day(2027, 3, 1), measured: every), Day(2027, 3, 1))
        XCTAssertEqual(YearBarMath.numberCame(locked: locked, today: Day(2027, 4, 9), measured: every), Day(2027, 3, 1))
        XCTAssertNil(YearBarMath.numberCame(locked: locked, today: Day(2027, 4, 9), measured: { _ in 3 }))
    }

    func testTheFirstNumberCarriesTheAverageWeek() {
        // 18 full nights in January's 31, 334 days left: 18 + 18 / 31 x 334 = 211.9.
        XCTAssertEqual(YearBarMath.carried(count: 18, week: YearBarMath.week(total: 18, measured: 31), daysLeft: 334), 210)
    }

    // MARK: On the way

    func testEvenPace() {
        // 23 February, today with it: 220 x 54 / 365 = 32.5, and there are 35.
        XCTAssertEqual(YearBarMath.ahead(count: 35, bar: 220, daysGone: Day(2027, 2, 23).ofYear, days: twenty7), 2)
        // The check-in counts to the end of the month before: 1 March, then 1 June.
        XCTAssertEqual(YearBarMath.ahead(count: 39, bar: 220, daysGone: Day(2027, 3, 1).ofYear - 1, days: twenty7), 3)
        XCTAssertEqual(YearBarMath.ahead(count: 76, bar: 220, daysGone: Day(2027, 6, 1).ofYear - 1, days: twenty7), -15)
        XCTAssertEqual(YearBarMath.evenPace(366, daysGone: 366, days: 366), 366)
        XCTAssertEqual(YearBarMath.ahead(count: 0, bar: 220, daysGone: 1, days: twenty7), 0, "the first day is not behind")
    }

    func testTheLowerBarIsWhatTheBestMonthReaches() {
        let months: [Double] = [17, 14, 16, 18, 11] + [Double](repeating: 0, count: 7)
        let left = twenty7 - (Day(2027, 6, 1).ofYear - 1)
        XCTAssertEqual(left, 214)
        XCTAssertEqual(YearBarMath.lowerBar(bar: 220, count: 76, months: months, year: 2027, daysLeft: left), 205)
        XCTAssertEqual(YearBarMath.weekly(bar: 220, count: 76, daysLeft: left).rounded(), 5)
        XCTAssertEqual(YearBarMath.weekly(bar: 205, count: 76, daysLeft: left).rounded(), 4)
        // On track there is nothing to lower: 39 and January's 20 of 31 reach past 220.
        XCTAssertNil(YearBarMath.lowerBar(bar: 220, count: 39, months: [20, 19] + [Double](repeating: 0, count: 10), year: 2027, daysLeft: 306))
        XCTAssertNil(YearBarMath.lowerBar(bar: 220, count: 0, months: [Double](repeating: 0, count: 12), year: 2027, daysLeft: 306))
    }

    // MARK: What counts

    func testWhatCounts() {
        let d = Day(2027, 1, 4)
        var inputs = YearBarInputs()
        inputs.asleepMin = [d: 420, d.adding(1): 419.9]
        inputs.onset = [d: 690, d.adding(1): 691, d.adding(2): 800]
        inputs.water = [d: 0.8, d.adding(1): 0.79]
        inputs.sessions = [.init(day: d, hours: 1.5, metres: 10_000, sport: "Running"), .init(day: d, hours: 0.5, metres: 20_000, sport: "Cycling")]
        func total(_ goal: YearBarGoal, _ limit: YearBarLimit = YearBarLimit()) -> Double {
            YearBarCount(goal, limit: limit, inputs: inputs).total(Day(2027, 1, 1), Day(2027, 12, 31))
        }
        XCTAssertEqual(total(.fullNights), 1)
        XCTAssertEqual(total(.asleepBy, YearBarLimit(asleepBy: 690)), 1, "11:30 PM is 690 minutes after noon")
        XCTAssertEqual(total(.asleepBy, YearBarLimit(asleepBy: 780)), 2, "1 AM comes after midnight")
        XCTAssertEqual(total(.water), 1)
        XCTAssertEqual(total(.sessions), 2)
        XCTAssertEqual(total(.activeHours), 2)
        XCTAssertEqual(total(.distance, YearBarLimit(sport: "Running")), 10_000)
        // A missing night is not there at all.
        XCTAssertEqual(YearBarCount(.fullNights, limit: YearBarLimit(), inputs: inputs).measured(Day(2027, 1, 1), Day(2027, 1, 31)), 2)
    }

    func testAnEasyDayFollowsAHardOneAlsoOverNewYear() {
        var inputs = YearBarInputs()
        inputs.strain = [Day(2026, 12, 31): 15, Day(2027, 1, 1): 5, Day(2027, 1, 2): 5, Day(2027, 1, 3): 14, Day(2027, 1, 5): 3]
        let count = YearBarCount(.easyDays, limit: YearBarLimit(hard: 14, easy: 6), inputs: inputs)
        XCTAssertEqual(count.total(Day(2027, 1, 1), Day(2027, 12, 31)), 1)
        XCTAssertEqual(count.days[Day(2027, 1, 1)], 1)
        XCTAssertEqual(count.days[Day(2027, 1, 5)], 0, "a day without a reading breaks the pair")
    }

    func testTheLimitsStayWhereTheyWereLocked() throws {
        var inputs = YearBarInputs()
        for n in 0..<20 { inputs.strain[Day(2026, 12, 1).adding(n)] = Double(n) }
        let limit = try XCTUnwrap(YearBarMath.limit(.easyDays, inputs: inputs))
        XCTAssertEqual(limit.hard, 14.25)
        XCTAssertEqual(try XCTUnwrap(limit.easy), 7.6, accuracy: 0.001)
        inputs.strain[Day(2026, 12, 22)] = 15
        inputs.strain[Day(2026, 12, 23)] = 7
        let before = YearBarCount(.easyDays, limit: limit, inputs: inputs)
        // Harder weeks later: worked out again the limits would move, the locked ones do not.
        for n in 0..<60 { inputs.strain[Day(2027, 3, 1).adding(n * 2)] = 19 }
        XCTAssertNotEqual(YearBarMath.limit(.easyDays, inputs: inputs), limit)
        let after = YearBarCount(.easyDays, limit: limit, inputs: inputs)
        XCTAssertEqual(before.days[Day(2026, 12, 23)], 1)
        XCTAssertEqual(after.days[Day(2026, 12, 23)], 1)
        XCTAssertNil(YearBarMath.limit(.easyDays, inputs: YearBarInputs()))
    }

    func testTheOwnTimeIsToTheHalfHour() {
        var inputs = YearBarInputs()
        for n in 0..<9 { inputs.onset[Day(2026, 5, 1).adding(n)] = 695 + Double(n) }
        XCTAssertEqual(YearBarMath.limit(.asleepBy, inputs: inputs)?.asleepBy, 690)
    }
}
