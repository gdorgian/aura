import XCTest
@testable import StrandAnalytics

final class SoberMathTests: XCTestCase {
    private let day = SoberMath.day
    private let utc = SoberMathTests.calendar("UTC")

    private static func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
    private func at(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0, _ minute: Int = 0, _ calendar: Calendar? = nil) -> Int {
        let c = calendar ?? utc
        return Int(c.date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute))!.timeIntervalSince1970)
    }
    private func dial(_ seconds: Int) -> SoberMath.Dial { .init(since: 0, now: seconds, calendar: utc) }
    private func toNext(_ seconds: Int) -> Double { SoberMath.toNext(since: 0, now: seconds, calendar: utc) }

    func testScheduleIsQuickEarlyThenYearly() {
        // From 1 Jan 1970: 1972 is the first leap year, so three years are 1,096 days.
        func reached(_ days: Int) -> [Int] { SoberMath.reached(since: 0, now: days * day, calendar: utc) }
        func next(_ days: Int) -> Int { SoberMath.next(since: 0, now: days * day, calendar: utc) }
        XCTAssertEqual(reached(0), [])
        XCTAssertEqual(reached(1), [1])
        XCTAssertEqual(reached(15), [1, 3, 7, 14])
        XCTAssertEqual(reached(1_095), [1, 3, 7, 14, 30, 60, 90, 180, 365, 730])
        XCTAssertEqual(reached(1_096), [1, 3, 7, 14, 30, 60, 90, 180, 365, 730, 1_095])
        XCTAssertEqual([next(0), next(14), next(200), next(365), next(800), next(1_095)], [1, 30, 365, 730, 1_095, 1_095])
        XCTAssertEqual(SoberMath.reached(since: 100, now: 0, calendar: utc), [], "a start still ahead")
        XCTAssertEqual(SoberMath.next(since: 100, now: 0, calendar: utc), 1)
    }

    func testRingFillsBetweenMilestones() {
        XCTAssertEqual(toNext(0), 0)
        XCTAssertEqual(toNext(day / 2), 0.5, accuracy: 1e-9)
        // 3 days to 7: two of four days done.
        XCTAssertEqual(toNext(5 * day), 0.5, accuracy: 1e-9)
    }

    func testSavedIsTheDailyAmountOverTheTime() {
        XCTAssertEqual(SoberMath.saved(perDay: 12, seconds: 10 * day), 120, accuracy: 1e-9)
        XCTAssertEqual(SoberMath.saved(perDay: 30, seconds: day / 2), 15, accuracy: 1e-9)
        XCTAssertEqual(SoberMath.saved(perDay: -5, seconds: day), 0)
    }

    func testResetsCutTheCounterIntoStretches() {
        let s = SoberMath.stretches(start: 0, end: nil, resets: [10 * day, -5, 25 * day], now: 30 * day)
        XCTAssertEqual(s.map(\.days), [10, 15, 5])
        // A stopped counter ends at its stop; a reset after it is ignored.
        let stopped = SoberMath.stretches(start: 0, end: 8 * day, resets: [9 * day], now: 30 * day)
        XCTAssertEqual(stopped.map(\.days), [8])
        XCTAssertEqual(SoberMath.stretches(start: 5, end: nil, resets: [], now: 5), [])
    }

    func testDailyMarksAreDatedWhenEachDayCompleted() {
        let marks = SoberMath.dailyMarks([SoberMath.Stretch(from: 100, to: 100 + 3 * day + 5)])
        XCTAssertEqual(marks.map(\.days), [1, 2, 3])
        XCTAssertEqual(marks.last?.date, Date(timeIntervalSince1970: TimeInterval(100 + 3 * day)))
    }

    func testTheDialHasALineForEachDayToTheNextMilestone() {
        let d23 = dial(23 * day + 6 * 3_600)
        XCTAssertEqual([d23.lines, d23.done, d23.years], [30, 23, 0])
        XCTAssertEqual(d23.growing, 0.25, accuracy: 1e-9)
        XCTAssertEqual(d23.width, 3)
        // The first hours: one line growing, an hour a mark.
        let first = dial(6 * 3_600)
        XCTAssertEqual([first.lines, first.done, first.marksPerDay], [1, 0, 24])
        XCTAssertEqual(first.growing, 0.25, accuracy: 1e-9)
        // Every count before a year aims at its next milestone and never fills the face early.
        for days in 0..<365 {
            let d = dial(days * day)
            XCTAssertEqual(d.lines, SoberMath.next(since: 0, now: days * day, calendar: utc))
            XCTAssertEqual(d.done, days)
            XCTAssertLessThan(d.done, d.lines)
        }
        XCTAssertEqual(dial(-5), dial(0))
    }

    func testFromAYearTheFaceIsClosedAndCountsTheYear() {
        XCTAssertEqual(dial(364 * day).years, 0)
        let one = dial(365 * day)
        XCTAssertEqual([one.lines, one.done, one.years], [365, 0, 1])
        let three = dial((3 * 365 + 1 + 42) * day)
        XCTAssertEqual([three.lines, three.done, three.years], [365, 42, 3])
        XCTAssertEqual(three.width, 0.7, accuracy: 0.01)
    }

    func testLinesThinAsTheFaceFills() {
        let widths = [30, 60, 90, 180, 365].map { dial(($0 - 1) * day).width }
        XCTAssertEqual(widths, widths.sorted(by: >))
        // They never touch: at the inner end (62 % of 118 pt) there is room for each line.
        for days in [29, 59, 89, 179, 364] {
            let d = dial(days * day)
            XCTAssertLessThan(d.width, 2 * .pi * 118 * 0.62 / Double(d.lines))
        }
    }

    // MARK: Years are calendar years

    func testAYearIsTheSameDayAndTimeAcrossLeapYears() {
        let since = at(2018, 12, 13, 21, 30)
        XCTAssertEqual(SoberMath.date(of: 8 * 365, since: since, calendar: utc), at(2026, 12, 13, 21, 30))
        // 8 × 365 days are over on 11 December, two leap days early.
        for (now, years, done) in [(at(2026, 12, 11, 22), 7, 363), (at(2026, 12, 12, 21, 30), 7, 364), (at(2026, 12, 13, 21, 29), 7, 364),
                                   (at(2026, 12, 13, 21, 30), 8, 0), (at(2026, 12, 25, 22), 8, 12)] {
            let d = SoberMath.Dial(since: since, now: now, calendar: utc)
            XCTAssertEqual([d.years, d.done, d.lines], [years, done, 365])
            XCTAssertEqual(SoberMath.reached(since: since, now: now, calendar: utc).last, years * 365)
            XCTAssertEqual(SoberMath.next(since: since, now: now, calendar: utc), (years + 1) * 365)
        }
        // Up to 180 days a milestone is that many times 24 hours.
        for m in SoberMath.schedule where m < 365 { XCTAssertEqual(SoberMath.date(of: m, since: since, calendar: utc), since + m * day) }
        for n in 1...40 { XCTAssertEqual(SoberMath.years(since: since, now: at(2018 + n, 12, 13, 21, 30), calendar: utc), n) }
    }

    func testAStartOn29FebruaryHasAnAnniversaryEveryYear() {
        let since = at(2024, 2, 29, 9)
        XCTAssertEqual((1...4).map { SoberMath.date(of: $0 * 365, since: since, calendar: utc) },
                       [at(2025, 2, 28, 9), at(2026, 2, 28, 9), at(2027, 2, 28, 9), at(2028, 2, 29, 9)])
        XCTAssertEqual(SoberMath.years(since: since, now: at(2025, 2, 28, 8, 59), calendar: utc), 0)
        XCTAssertEqual(SoberMath.years(since: since, now: at(2025, 2, 28, 9), calendar: utc), 1)
        XCTAssertEqual(SoberMath.years(since: since, now: at(2028, 2, 28, 9), calendar: utc), 3)
    }

    func testTheLastDayOfALeapYearLightsEveryLine() {
        let since = at(2023, 6, 1)
        let first = SoberMath.Dial(since: since, now: at(2024, 5, 31, 12), calendar: utc)
        XCTAssertEqual([first.years, first.lines, first.done], [0, 365, 365])
        XCTAssertEqual(first.growing, 0)
        XCTAssertEqual(SoberMath.next(since: since, now: at(2024, 5, 31, 12), calendar: utc), 365)
    }

    func testTheClockChangesAndATimeZoneMoves() {
        let athens = Self.calendar("Europe/Athens"), york = Self.calendar("America/New_York")
        // Summer time began on 29 March 2026 and begins on 28 March 2027: the year is an hour short of 365 days.
        let spring = at(2026, 3, 28, 12, 0, athens), next = at(2027, 3, 28, 12, 0, athens)
        XCTAssertEqual(next - spring, 365 * day - 3_600)
        XCTAssertEqual(SoberMath.date(of: 365, since: spring, calendar: athens), next)
        XCTAssertEqual(SoberMath.years(since: spring, now: next, calendar: athens), 1)
        XCTAssertEqual(SoberMath.years(since: spring, now: next - 1, calendar: athens), 0)
        // 29 February in Athens was still the 28th in New York, so there the year ends 24 hours later.
        let since = at(2024, 2, 29, 3, 0, athens)
        XCTAssertEqual(SoberMath.date(of: 365, since: since, calendar: athens), at(2025, 2, 28, 3, 0, athens))
        XCTAssertEqual(SoberMath.date(of: 365, since: since, calendar: york), at(2025, 2, 28, 20, 0, york))
        // Another calendar's year is not used: only its time zone.
        var islamic = Calendar(identifier: .islamicUmmAlQura)
        islamic.timeZone = athens.timeZone
        XCTAssertEqual(SoberMath.date(of: 365, since: since, calendar: islamic), at(2025, 2, 28, 3, 0, athens))
    }

    func testATierOfYearsComesOnTheAnniversary() {
        let since = at(2023, 6, 1)
        let marks = SoberMath.dailyMarks([.init(from: since, to: at(2025, 6, 2))], calendar: utc)
        func first(_ tier: Int) -> Int? { marks.first { $0.days >= tier }.map { Int($0.date.timeIntervalSince1970) } }
        XCTAssertEqual(first(365), at(2024, 6, 1))
        XCTAssertEqual(first(730), at(2025, 6, 1))
        XCTAssertEqual(first(90), since + 90 * day)
        XCTAssertEqual(marks.map(\.days), marks.map(\.days).sorted())
        XCTAssertEqual(marks.last?.days, 732)
    }
}
