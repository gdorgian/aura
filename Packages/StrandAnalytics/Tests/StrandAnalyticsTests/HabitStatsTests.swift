import XCTest
@testable import StrandAnalytics

final class HabitStatsTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        c.firstWeekday = 2
        return c
    }
    /// Sunday 20 December 2026, the last day of its week.
    private var today: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 20))! }
    private func entry(_ daysAgo: Int, minute: Int? = nil, seconds: Int? = nil, count: Int = 1) -> HabitStats.Entry {
        .init(day: calendar.date(byAdding: .day, value: -daysAgo, to: today)!, minute: minute, seconds: seconds, count: count)
    }
    private func read(_ entries: [HabitStats.Entry]) -> HabitStats.Summary {
        HabitStats.summary(entries, today: today, calendar: calendar)
    }

    func testTooFewLogsSayNothing() {
        let s = read([entry(1, minute: 600, seconds: 900), entry(3, minute: 610, seconds: 900)])
        XCTAssertEqual(s.total, 2)
        XCTAssertNil(s.perWeek)
        XCTAssertNil(s.averageSeconds)
        XCTAssertNil(s.usualMinute)
    }

    func testTimesAWeekCountFromTheFirstLog() {
        // Two weeks in, four times: twice a week, not four over twelve weeks.
        XCTAssertEqual(read([entry(13), entry(9), entry(4), entry(0)]).perWeek!, 2, accuracy: 0.001)
        // Three on one day is three in its first week.
        XCTAssertEqual(read([entry(0), entry(0), entry(0)]).perWeek!, 3, accuracy: 0.001)
    }

    func testAnOlderLogMeansAllTheWeeksCount() {
        let s = read([entry(120), entry(20), entry(12), entry(5), entry(2, count: 3)])
        XCTAssertEqual(s.total, 6, "the one before the weeks shown is not counted")
        XCTAssertEqual(s.perWeek!, 0.5, accuracy: 0.001)
    }

    func testOnlyLogsWithAnEndHaveALength() {
        let s = read([entry(1, seconds: 600), entry(2, seconds: 1200), entry(3, seconds: 1800), entry(4), entry(5)])
        XCTAssertEqual(s.averageSeconds, 1200)
        XCTAssertEqual(s.withEnd, 3)
        XCTAssertEqual(read([entry(1), entry(2), entry(3)]).withEnd, 0)
    }

    func testUsualTimeMeetsAtMidnightAndNeedsATimeOfDay() {
        XCTAssertEqual(read([entry(1, minute: 23 * 60 + 30), entry(2, minute: 0), entry(3, minute: 30)]).usualMinute, 0)
        let spread = read([entry(1, minute: 8 * 60), entry(2, minute: 20 * 60), entry(3, minute: 8 * 60), entry(4, minute: 20 * 60)])
        XCTAssertNil(spread.usualMinute)
        XCTAssertEqual(spread.withTime, 4)
    }

    func testEmptyWeeksAreShownAndThisWeekIsLast() {
        let s = read([entry(0), entry(6), entry(7), entry(28)])
        XCTAssertEqual(s.weeks.count, HabitStats.weeksShown)
        XCTAssertEqual(s.weeks.suffix(5).map(\.count), [1, 0, 0, 1, 2])
        XCTAssertEqual(read([]).weeks.map(\.count), Array(repeating: 0, count: HabitStats.weeksShown))
    }
}
