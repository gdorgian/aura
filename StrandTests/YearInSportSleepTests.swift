import XCTest
@testable import NOOP_Staging

/// Year in Sport's Sleep chapter: the usual bedtime across midnight, its shift, the monthly averages and the
/// 60-night gate.
final class YearInSportSleepTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private var year: DateInterval {
        let start = cal.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        return DateInterval(start: start, end: cal.date(byAdding: .year, value: 1, to: start)!)
    }

    /// A night that ends on the given day of 2026 after going to bed at `hour:minute` (the evening before
    /// when the hour is 12 or later).
    private func night(day: Int, hour: Int, minute: Int = 0, asleep: Double = 420) -> NoopYearRecap.SleepNight {
        let wake = cal.date(byAdding: .day, value: day, to: year.start)!.addingTimeInterval(7 * 3600)
        let wakeDay = cal.startOfDay(for: wake)
        let bedDay = hour >= 12 ? cal.date(byAdding: .day, value: -1, to: wakeDay)! : wakeDay
        let onset = cal.date(bySettingHour: hour, minute: minute, second: 0, of: bedDay)!
        return NoopYearRecap.SleepNight(onset: onset, wake: wake, asleepMin: asleep)
    }

    func testMinutesAfterNoonSortsAcrossMidnight() {
        XCTAssertEqual(NoopYearRecap.minutesAfterNoon(night(day: 10, hour: 23, minute: 30).onset, calendar: cal), 690)
        XCTAssertEqual(NoopYearRecap.minutesAfterNoon(night(day: 10, hour: 0, minute: 30).onset, calendar: cal), 750)
        XCTAssertEqual(NoopYearRecap.minutesAfterNoon(night(day: 10, hour: 12).onset, calendar: cal), 0)
    }

    func testMedianBedtimeAcrossMidnight() {
        // Half the nights at 23:30, half at 00:30: the middle is midnight, not noon.
        let nights = (0..<60).map { night(day: $0, hour: $0 % 2 == 0 ? 23 : 0, minute: 30) }
        let b = NoopYearRecap.bedtimes(nights, year: year, calendar: cal)
        XCTAssertEqual(b?.usual, 720)
        XCTAssertEqual(NoopYearRecap.median([1, 3, 2]), 2)
        XCTAssertNil(NoopYearRecap.median([]))
    }

    func testShiftComparesTheFirstAndLastThirtyNights() {
        let early = (0..<30).map { night(day: $0, hour: 23) }
        let late = (300..<330).map { night(day: $0, hour: 0, minute: 15) }
        let b = NoopYearRecap.bedtimes(late + early, year: year, calendar: cal)
        XCTAssertEqual(b?.shift, 75)
        XCTAssertEqual(b?.nights, 60)
        // The chart keeps at least three whole hours, inside 18:00 to 06:00, with gridlines inside it.
        if let b {
            XCTAssertGreaterThanOrEqual(b.high - b.low, 180)
            XCTAssertTrue(b.low >= 360 && b.high <= 1080)
            XCTAssertTrue(b.grid.allSatisfy { $0 > b.low && $0 < b.high })
            XCTAssertTrue(b.dots.allSatisfy { $0.x >= 0 && $0.x <= 1 })
        }
    }

    func testOddNightIsHeldInsideTheChartButCountsInTheMedian() {
        var nights = (0..<99).map { night(day: $0, hour: 23) }
        nights.append(night(day: 120, hour: 9))   // 09:00, after the chart's 06:00 edge
        let b = NoopYearRecap.bedtimes(nights, year: year, calendar: cal)!
        XCTAssertEqual(b.usual, 660)
        XCTAssertLessThanOrEqual(b.dots.map(\.y).max()!, b.high)
        XCTAssertLessThanOrEqual(b.high, 1080)
    }

    func testMonthlyAveragesSkipThinMonths() {
        // January: 31 nights of 7 h; February: 4 nights of 9 h; June: 30 nights of 8 h.
        var nights = (0..<31).map { night(day: $0, hour: 23, asleep: 420) }
        nights += (31..<35).map { night(day: $0, hour: 23, asleep: 540) }
        nights += (151..<181).map { night(day: $0, hour: 23, asleep: 480) }
        let s = NoopYearRecap.sleepYear(nights, calendar: cal)!
        XCTAssertEqual(s.months[0], 420)
        XCTAssertNil(s.months[1])
        XCTAssertEqual(s.months[5], 480)
        XCTAssertEqual(s.longestMonth, 5)
        XCTAssertEqual(s.nights, 65)
        XCTAssertEqual(s.hours, (31 * 420 + 4 * 540 + 30 * 480) / 60)
    }

    func testBothPagesNeedSixtyNights() {
        let fiftyNine = (0..<59).map { night(day: $0, hour: 23) }
        XCTAssertNil(NoopYearRecap.sleepYear(fiftyNine, calendar: cal))
        XCTAssertNil(NoopYearRecap.bedtimes(fiftyNine, year: year, calendar: cal))
        let sixty = fiftyNine + [night(day: 59, hour: 23)]
        XCTAssertNotNil(NoopYearRecap.sleepYear(sixty, calendar: cal))
        XCTAssertNotNil(NoopYearRecap.bedtimes(sixty, year: year, calendar: cal))
    }
}
