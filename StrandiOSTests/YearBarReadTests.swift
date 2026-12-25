import XCTest
@testable import NOOP_Staging

/// What the year bar's screens are handed, over the made-up year of the pictures (`NoopYearBarDemo`).
@MainActor
final class YearBarReadTests: XCTestCase {
    private func read(_ state: String) -> NoopYearBarRead { NoopYearBarDemo.made(state).read }

    func testAYearOfNightsOffersTheThreeHeightsAndItsBest() throws {
        let r = read("choose")
        XCTAssertEqual(r.tier, .year)
        XCTAssertEqual(r.suggested, .fullNights)
        let nights = try XCTUnwrap(r.offers.first { $0.goal == .fullNights })
        XCTAssertEqual(nights.past?.total, 193)
        XCTAssertEqual(nights.heights.map(\.value), [205, 220, 245])
        XCTAssertEqual(nights.suggested?.value, 220)
        let best = try XCTUnwrap(r.bests)
        XCTAssertEqual(best.past.bestMonth, 5)
        XCTAssertEqual(best.past.months[5], 24)
        XCTAssertEqual(best.mostSteps, .init(day: YearBarDay(2026, 7, 5), value: 27_480))
        XCTAssertEqual(best.longestNight?.value, 552)
        XCTAssertEqual(best.longestSession?.sport, "Hiking")
        XCTAssertTrue(r.offers.contains { $0.goal == .distance })
        XCTAssertNil(r.standing)
    }

    func testWaterIsOfferedOnlyWhileItIsOn() {
        var days = YearBarInputs()
        for i in 0..<120 {
            days.asleepMin[YearBarDay(2026, 3, 1).adding(i)] = 440
            days.water[YearBarDay(2026, 3, 1).adding(i)] = 1
        }
        let today = YearBarDay(2027, 1, 1)
        XCTAssertFalse(NoopYearBarRead.make(days, today: today, record: nil, waterOn: false).offers.contains { $0.goal == .water })
        XCTAssertTrue(NoopYearBarRead.make(days, today: today, record: nil, waterOn: true).offers.contains { $0.goal == .water })
    }

    func testAWeekOffersAWeeklyBarAndNoDataADirection() throws {
        let week = read("week")
        XCTAssertEqual(week.tier, .week)
        XCTAssertEqual(week.daysIn, 7)
        let nights = try XCTUnwrap(week.offers.first { $0.goal == .fullNights })
        XCTAssertEqual(nights.week.compactMap { $0 }.filter { $0 }.count, 4)
        XCTAssertNil(nights.past)
        XCTAssertEqual(nights.suggested?.value, 4)
        XCTAssertEqual(week.numberDay, YearBarDay(2027, 2, 1))
        let none = read("direction")
        XCTAssertEqual(none.tier, .direction)
        XCTAssertTrue(none.offers.allSatisfy(\.heights.isEmpty))
        XCTAssertNil(none.bests)
    }

    func testAYearWithNothingToCountIsADirection() {
        var days = YearBarInputs()
        // Worn, but no goal reaches a total.
        for i in 0..<120 { days.asleepMin[YearBarDay(2026, 3, 1).adding(i)] = 300 }
        let r = NoopYearBarRead.make(days, today: YearBarDay(2027, 1, 1), record: nil, waterOn: true)
        XCTAssertEqual(r.tier, .direction)
        XCTAssertFalse(r.offers.isEmpty)
    }

    func testTheCheckInReadsTheMonthBefore() throws {
        let s = try XCTUnwrap(read("month").standing), month = try XCTUnwrap(s.checkIn)
        XCTAssertEqual(month.key, "2027-03")
        XCTAssertEqual(month.month, 2)
        XCTAssertEqual(month.monthCount, 19)
        XCTAssertEqual(month.count, 39)
        XCTAssertEqual(month.ahead, 3)
        XCTAssertNil(month.lower)
        XCTAssertEqual(month.missing, 0)
        XCTAssertEqual(month.asleepFull, 674)
        XCTAssertEqual(month.move.heights.map(\.value), [210, 220, 230])
    }

    func testABarOutOfReachOffersALowerOneAndKeepsTheNights() throws {
        let month = try XCTUnwrap(read("month-behind").standing?.checkIn)
        XCTAssertEqual(month.count, 76)
        XCTAssertEqual(month.monthCount, 11)
        XCTAssertEqual(month.lower, 205)
        XCTAssertEqual(month.bestMonth, 3)
        XCTAssertEqual(month.asleepBest, 672)
        XCTAssertEqual(month.asleepMonth, 718)
    }

    func testBetweenCheckInsTheMonthSoFarHasNoKeyAndNoLowerBar() throws {
        let s = try XCTUnwrap(read("month-now").standing)
        XCTAssertNil(s.checkIn)
        let now = try XCTUnwrap(s.soFar)
        XCTAssertNil(now.key)
        XCTAssertNil(now.lower)
        XCTAssertEqual(now.monthCount, 15)
        XCTAssertEqual(s.count, 35)
        XCTAssertEqual(s.ahead, 2)
    }

    private func bar(_ goal: YearBarGoal, _ limit: YearBarLimit, _ bar: Double?) -> YearBarRecord {
        var record = YearBarRecord(year: 2027)
        record.goal = goal
        record.limit = limit
        record.lockedOn = "2027-01-01"
        record.bar = bar
        return record
    }

    /// An easy day counts once it is over: in the morning every day is still easy.
    func testTodayIsNotAnEasyDayYet() {
        var days = YearBarInputs()
        days.strain = [YearBarDay(2027, 1, 5): 16, YearBarDay(2027, 1, 6): 2]
        let record = bar(.easyDays, YearBarLimit(hard: 14, easy: 6), 40)
        func count(_ d: Int) -> Double? { NoopYearBarRead.make(days, today: YearBarDay(2027, 1, d), record: record, waterOn: false).standing?.count }
        XCTAssertEqual(count(6), 0)
        XCTAssertEqual(count(7), 1)
    }

    func testADistanceIsCountedInWholeKilometres() throws {
        var days = YearBarInputs()
        // An even pace is 10 km on 10 January; 600 m more is not ahead.
        days.sessions = [.init(day: YearBarDay(2027, 1, 4), hours: 1, metres: 10_600, sport: "Running")]
        let record = bar(.distance, YearBarLimit(sport: "Running"), 365_000)
        XCTAssertEqual(NoopYearBarRead.make(days, today: YearBarDay(2027, 1, 10), record: record, waterOn: false).standing?.ahead, 0)
        // Behind on 1 June with May's 40 km as the best month: the lower bar is a round one.
        days.sessions = [.init(day: YearBarDay(2027, 5, 4), hours: 4, metres: 40_300, sport: "Running")]
        let month = try XCTUnwrap(NoopYearBarRead.make(days, today: YearBarDay(2027, 6, 1), record: record, waterOn: false).standing?.checkIn)
        XCTAssertEqual(month.lower, 325_000)
    }

    /// The first number for easy days keeps under nine in ten of the hard ones.
    func testTheFirstNumberForEasyDaysFollowsTheHardOnes() throws {
        var days = YearBarInputs()
        for i in 0..<31 { days.strain[YearBarDay(2027, 1, 1).adding(i)] = i % 2 == 0 ? 16 : 4 }
        let number = try XCTUnwrap(NoopYearBarRead.make(days, today: YearBarDay(2027, 2, 1), record: bar(.easyDays, YearBarLimit(hard: 14, easy: 6), nil),
                                                        waterOn: false).standing?.number)
        // 16 hard days of 31: 188 in a year, nine in ten of them 169.5.
        XCTAssertLessThanOrEqual(number.heights.map(\.value).max() ?? 0, 170)
    }

    /// Tonight's night is still to come: it is not one that was missed.
    func testANightNotSleptYetIsNotMissing() {
        var days = YearBarInputs()
        for i in 0..<10 { days.asleepMin[YearBarDay(2027, 1, 1).adding(i)] = 440 }
        var record = YearBarRecord(year: 2027)
        record.goal = .fullNights
        record.lockedOn = "2027-01-01"
        record.bar = 200
        XCTAssertEqual(NoopYearBarRead.make(days, today: YearBarDay(2027, 1, 11), record: record, waterOn: false).standing?.soFar?.missing, 0)
        XCTAssertEqual(NoopYearBarRead.make(days, today: YearBarDay(2027, 1, 13), record: record, waterOn: false).standing?.soFar?.missing, 2)
    }

    func testTheCardIsReachedAndTheFirstNumberComes() throws {
        XCTAssertEqual(read("card-reached").standing?.reached, true)
        XCTAssertEqual(read("card-even").standing?.ahead, 0)
        XCTAssertLessThan(try XCTUnwrap(read("card-behind").standing?.ahead), 0)
        let s = try XCTUnwrap(read("number").standing)
        XCTAssertEqual(s.numberDay, YearBarDay(2027, 2, 1))
        XCTAssertFalse(try XCTUnwrap(s.number).heights.isEmpty)
    }

    func testEveryScreenOfTheDemoHasSomethingToShow() {
        for state in NoopYearBarDemo.screens where state != "card-waiting" {
            let r = read(state)
            XCTAssertTrue(r.standing != nil || !r.offers.isEmpty, state)
        }
    }
}
