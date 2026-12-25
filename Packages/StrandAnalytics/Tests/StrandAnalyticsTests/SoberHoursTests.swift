import XCTest
@testable import StrandAnalytics

/// The rule for the wearer's own hard hours (design 3.4), at its edges.
final class SoberHoursTests: XCTestCase {
    private func calendar(_ zone: String = "Europe/Athens") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        c.firstWeekday = 2
        return c
    }

    /// Wednesday 16 December 2026, 12:00; its week begins on Monday the 14th.
    private func now(_ c: Calendar) -> Date { c.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))! }

    /// `hour` on the day `back` days before Monday the 14th.
    private func at(_ back: Int, _ hour: Int, _ minute: Int = 0, _ c: Calendar) -> Date {
        c.date(from: DateComponents(year: 2026, month: 12, day: 14 - back, hour: hour, minute: minute))!
    }

    func testGroupedTimesGiveTheWindowAndItsCount() {
        let c = calendar()
        // Eleven between 18:00 and 21:00, nine spread over the day, on ten days.
        let evening = (1...11).map { at($0 % 10 + 1, 18 + $0 % 3, 10, c) }
        let other = (1...9).map { at($0, 7 + $0, 0, c) }
        let w = SoberHours.learned(evening + other, now: now(c), calendar: c).window(weekend: false)
        XCTAssertEqual(w, .init(start: 18, inside: 11, of: 20))
        XCTAssertEqual(w?.end, 21)
    }

    func testEvenTimesGiveNone() {
        let c = calendar()
        let even = (0..<48).map { at($0 % 12 + 1, 7 + $0 % 16, 0, c) }
        XCTAssertEqual(SoberHours.learned(even, now: now(c), calendar: c), .init())
    }

    func testNineteenUrgesOrSixDaysAreTooFew() {
        let c = calendar()
        XCTAssertNil(SoberHours.learned((0..<19).map { at($0 % 10 + 1, 20, 0, c) }, now: now(c), calendar: c).all)
        XCTAssertNil(SoberHours.learned((0..<30).map { at($0 % 6 + 1, 20, $0, c) }, now: now(c), calendar: c).all)
        XCTAssertNotNil(SoberHours.learned((0..<20).map { at($0 % 7 + 1, 20, $0, c) }, now: now(c), calendar: c).all)
    }

    func testAWindowRunsOverMidnight() {
        let c = calendar()
        let night = (0..<21).map { i in i % 3 == 0 ? at(i % 10 + 1, 23, 0, c) : at(i % 10 + 1, i % 3 - 1, 30, c) }
        let w = SoberHours.learned(night, now: now(c), calendar: c).all
        XCTAssertEqual(w?.start, 23)
        XCTAssertEqual(w?.end, 2)
        XCTAssertEqual(w?.inside, 20)
    }

    func testAfterMidnightIsStillTheEveningBefore() {
        let c = calendar()
        // Each evening has one at 23:00 and one at 00:30 on the next date. Six evenings touch seven dates, and stay six.
        func evenings(_ n: Int) -> [Date] { (0..<24).map { $0 % 2 == 0 ? at($0 / 2 % n + 2, 23, 0, c) : at($0 / 2 % n + 1, 0, 30, c) } }
        XCTAssertNil(SoberHours.learned(evenings(6), now: now(c), calendar: c).all)
        XCTAssertNotNil(SoberHours.learned(evenings(7), now: now(c), calendar: c).all)
    }

    func testTheHoursAreTheWearersClockInEveryZone() {
        for zone in ["Europe/Athens", "America/Los_Angeles", "Asia/Kolkata", "Pacific/Auckland"] {
            let c = calendar(zone)
            let w = SoberHours.learned((0..<20).map { at($0 % 9 + 1, 21, 0, c) }, now: now(c), calendar: c).all
            XCTAssertEqual(w?.start, 21, zone)
        }
        // The same moments read in another zone move with its clock.
        let athens = calendar(), berlin = calendar("Europe/Berlin")
        let times = (0..<20).map { at($0 % 9 + 1, 21, 0, athens) }
        XCTAssertEqual(SoberHours.learned(times, now: now(berlin), calendar: berlin).all?.start, 20)
    }

    func testNothingMovesDuringTheWeek() {
        let c = calendar()
        let nineteen = (0..<19).map { at($0 % 10 + 1, 20, 0, c) }
        let today = c.date(byAdding: .hour, value: -2, to: now(c))!
        XCTAssertNil(SoberHours.learned(nineteen + [today], now: now(c), calendar: c).all, "the twentieth came this week")
        let next = c.date(byAdding: .day, value: 7, to: now(c))!
        XCTAssertNotNil(SoberHours.learned(nineteen + [today], now: next, calendar: c).all)
    }

    func testWhenTheNewestNoLongerFitTheHoursGoBackAndSaySo() {
        let c = calendar()
        // Forty at 20:00 up to a week before, then twenty at noon this last week.
        let old = (0..<40).map { at($0 % 20 + 8, 20, $0, c) }
        let lately = (0..<20).map { at($0 % 7 + 1, 11 + $0 % 2, $0, c) }
        let learned = SoberHours.learned(old + lately, now: now(c), calendar: c)
        XCTAssertNil(learned.all)
        XCTAssertTrue(learned.wentBack)
        let later = c.date(byAdding: .day, value: 14, to: now(c))!
        XCTAssertFalse(SoberHours.learned(old + lately, now: later, calendar: c).wentBack, "said for one week")
    }

    func testOldUrgesAreForgotten() {
        let c = calendar()
        XCTAssertNil(SoberHours.learned((0..<30).map { at($0 % 10 + 61, 20, 0, c) }, now: now(c), calendar: c).all)
    }

    func testWeekendsStandApartOnlyWhenBothSidesMeetTheRule() {
        let c = calendar()
        // The 14th is a Monday: 1 and 2 days back are Sunday and Saturday.
        let weekend = (0..<24).map { at($0 % 8 / 2 * 7 + 1 + $0 % 2, 13, $0, c) }
        let weekday = (0..<24).map { at($0 % 8 / 5 * 7 + 3 + $0 % 5, 21, $0, c) }
        let both = SoberHours.learned(weekend + weekday, now: now(c), calendar: c)
        XCTAssertEqual(both.window(weekend: true)?.start, 13)
        XCTAssertEqual(both.window(weekend: false)?.start, 21)
        let few = SoberHours.learned(Array(weekend.prefix(6)) + weekday, now: now(c), calendar: c)
        XCTAssertNil(few.weekend)
        XCTAssertEqual(few.window(weekend: true), few.all, "one side alone: the same hours every day")
    }
}
