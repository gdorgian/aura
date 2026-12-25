import XCTest
@testable import StrandFitness

final class ProgressStatsTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// Monday 2026-10-05 plus `n` days, at `hour`.
    private func day(_ n: Int, hour: Int = 9) -> Date {
        cal.date(byAdding: .hour, value: n * 24 + hour, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    func testWeeksAroundTheStartCountTheHabitsAndLeaveTheRunningWeekOut() {
        var s = TrophySources()
        // Every day of 8 weeks: a score; nights of 7 h on Mondays and Tuesdays; a session on Wednesdays, on a red day.
        for n in 0..<56 {
            let weekday = n % 7
            s.days.append(.init(date: day(n), recovery: weekday == 2 ? 20 : 70, strain: weekday == 2 ? 15 : 5,
                                sleepMin: weekday < 2 ? 450 : 360))
            if weekday == 2 { s.sessions.append(.init(start: day(n), durationS: 3_600, sport: "Run", kind: .run, distanceM: nil)) }
            s.sleepOnsets.append(day(n, hour: 23))
        }
        let worn = (0..<56).filter { $0 % 7 != 6 }.map { day($0) }
        // Trophies started in week 5; it is now the middle of week 8.
        let weeks = ProgressStats.weeks(s, worn: worn, start: day(28), now: day(52), calendar: cal)
        XCTAssertEqual(weeks.count, 7, "4 before, 3 whole weeks after")
        XCTAssertEqual(weeks[0], ProgressStats.Week(start: cal.startOfDay(for: day(0)), nights: 2, worn: 6, sessions: 1, rest: 6,
                                                    green: 6, bigDays: 1, redSessions: 1, bedtimeSpread: 0))
        let before = ProgressStats.average(weeks, start: day(28), from: -4, to: 0, calendar: cal)
        XCTAssertEqual(before?.weeks, 4)
        XCTAssertEqual(before?.nights, 2)
        XCTAssertEqual(ProgressStats.average(weeks, start: day(28), from: 0, to: 4, calendar: cal)?.weeks, 3)
        XCTAssertNil(ProgressStats.average(weeks, start: day(28), from: 4, to: 12, calendar: cal))
        XCTAssertEqual(ProgressStats.week(weeks, start: day(28), number: 2, calendar: cal)?.worn, 6)
        XCTAssertNil(ProgressStats.week(weeks, start: day(28), number: 4, calendar: cal))
    }

    func testBedtimeSpreadReadsAcrossMidnight() {
        XCTAssertEqual(ProgressStats.spread([day(0, hour: 23), day(1, hour: 25)], calendar: cal), 60)
        XCTAssertNil(ProgressStats.spread([day(0, hour: 23)], calendar: cal))
    }
}
