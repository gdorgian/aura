import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Year in Sport's Wear run page: the longest run of measured days, its year edges, a leap year and the
/// 14-day gate.
final class YearInSportWearRunTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func year(_ y: Int) -> DateInterval {
        let start = cal.date(from: DateComponents(year: y, month: 1, day: 1))!
        return DateInterval(start: start, end: cal.date(byAdding: .year, value: 1, to: start)!)
    }

    /// Mid-afternoon of each given day of the year (0 is 1 January).
    private func days(_ indices: [Int], in y: Int = 2026) -> [Date] {
        indices.map { cal.date(byAdding: .day, value: $0, to: year(y).start)!.addingTimeInterval(15 * 3600) }
    }

    func testLongestRunTakesTheLongestAndTheEarliestOnATie() {
        XCTAssertNil(NoopYearRecap.longestRun([]))
        XCTAssertNil(NoopYearRecap.longestRun([false, false]))
        XCTAssertEqual(NoopYearRecap.longestRun([true, true, false, true, true, true, false]), 3..<6)
        XCTAssertEqual(NoopYearRecap.longestRun([true, true, false, true, true]), 0..<2)
        XCTAssertEqual(NoopYearRecap.longestRun([false, true, true, true]), 1..<4)
    }

    func testRunFromTheFirstOfJanuaryWithAGap() {
        // 1 to 20 January, a gap on the 21st, then ten days.
        let w = NoopYearRecap.wearRun(measured: days(Array(0..<20) + Array(21..<31)), year: year(2026), calendar: cal)!
        XCTAssertEqual(w.days, 20)
        XCTAssertEqual(w.first, year(2026).start)
        XCTAssertEqual(w.last, cal.date(from: DateComponents(year: 2026, month: 1, day: 20)))
        XCTAssertEqual(w.months[0][19], .run)
        XCTAssertEqual(w.months[0][20], .off)
        XCTAssertEqual(w.months[0][21], .on)
    }

    func testRunEndsOnTheThirtyFirstOfDecemberAndDaysOutsideTheYearDoNotCount() {
        // The last 15 days of 2026, and the first days of 2027 after them.
        let measured = days(Array(350..<365)) + days(Array(0..<10), in: 2027)
        let w = NoopYearRecap.wearRun(measured: measured, year: year(2026), calendar: cal)!
        XCTAssertEqual(w.days, 15)
        XCTAssertEqual(w.last, cal.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        XCTAssertEqual(w.months[11].last, .run)
        XCTAssertEqual(w.months.map(\.count).reduce(0, +), 365)
    }

    func testLeapYearHasTheTwentyNinthOfFebruary() {
        // 20 February to 10 March 2024 runs through the 29th.
        let w = NoopYearRecap.wearRun(measured: days(Array(50..<70), in: 2024), year: year(2024), calendar: cal)!
        XCTAssertEqual(w.months[1].count, 29)
        XCTAssertEqual(w.months.map(\.count).reduce(0, +), 366)
        XCTAssertEqual(w.months[1][28], .run)
        XCTAssertEqual(w.days, 20)
    }

    func testTheRunNeedsFourteenDays() {
        XCTAssertNil(NoopYearRecap.wearRun(measured: days(Array(100..<113)), year: year(2026), calendar: cal))
        XCTAssertEqual(NoopYearRecap.wearRun(measured: days(Array(100..<114)), year: year(2026), calendar: cal)?.days, 14)
    }

    func testADayCountsWithHeartRateOrSleepOnly() {
        func row(restingHr: Int? = nil, strain: Double? = nil, sleep: Double? = nil, steps: Int? = nil) -> DailyMetric {
            DailyMetric(day: "2026-03-01", totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil,
                        lightMin: nil, disturbances: nil, restingHr: restingHr, avgHrv: nil, recovery: nil,
                        strain: strain, exerciseCount: nil, steps: steps)
        }
        XCTAssertTrue(NoopYearRecap.measured(row(restingHr: 52)))
        XCTAssertTrue(NoopYearRecap.measured(row(strain: 8.4)))
        XCTAssertTrue(NoopYearRecap.measured(row(sleep: 420)))
        XCTAssertFalse(NoopYearRecap.measured(row(steps: 6000)))
        XCTAssertFalse(NoopYearRecap.measured(row()))
    }
}
