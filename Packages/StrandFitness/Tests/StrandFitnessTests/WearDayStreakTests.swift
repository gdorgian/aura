import XCTest
@testable import StrandFitness

final class WearDayStreakTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// 2026-10-05 is a Monday.
    private func day(_ n: Int) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    private let full = 20.0 * 3_600

    /// `hours` per day index; synced through the end of `synced` (default: the start of today), read at 15:00 of `today`.
    private func read(_ hours: [Int: Double], today: Int, synced: Int? = nil) -> WearDayStreak.Reading {
        let coverage = Dictionary(uniqueKeysWithValues: hours.map { (day($0.key).addingTimeInterval(3_600), $0.value * 3_600) })
        let through = day((synced ?? (today - 1)) + 1)
        return WearDayStreak.reading(coverage: coverage, syncedThrough: through,
                                     today: day(today).addingTimeInterval(15 * 3_600), calendar: cal)
    }

    func testNoDataIsEmpty() {
        let r = read([:], today: 2)
        XCTAssertEqual(r.current, 0)
        XCTAssertEqual(r.best, 0)
        XCTAssertEqual(r.week.map(\.day), [.beforeStart, .beforeStart, .pending, .upcoming, .upcoming, .upcoming, .upcoming])
    }

    func testWornDaysInARowCount() {
        let r = read([0: 20, 1: 18, 2: 22], today: 3)
        XCTAssertEqual(r.current, 3)
        XCTAssertEqual(r.best, 3)
    }

    /// Paired at 21:00: two hours on the first day still start the count.
    func testAPartialFirstDayCounts() {
        let r = read([0: 2, 1: 20], today: 2)
        XCTAssertEqual(r.current, 2)
        XCTAssertEqual(r.week[0].day, .worn)
    }

    /// Today has only three hours so far: pending, the run holds.
    func testTodayInProgressNeverBreaks() {
        let r = read([0: 20, 1: 20, 2: 3], today: 2)
        XCTAssertEqual(r.current, 2)
        XCTAssertEqual(r.week[2].day, .pending)
    }

    /// Yesterday not synced yet reads pending, not missed.
    func testAnUnsyncedDayIsPending() {
        let r = read([0: 20, 1: 20], today: 3, synced: 1)
        XCTAssertEqual(r.current, 2)
        XCTAssertEqual(r.week[2].day, .pending)
    }

    /// A whole synced day without enough wear resets to zero; the best stays.
    func testAMissedDayResets() {
        let r = read([0: 20, 1: 20, 2: 20, 3: 1], today: 4)
        XCTAssertEqual(r.current, 0)
        XCTAssertEqual(r.best, 3)
        XCTAssertEqual(r.week.map(\.day), [.worn, .worn, .worn, .missed, .pending, .upcoming, .upcoming])
    }

    /// Back on after a break: the day it goes back on starts a new run, even partly worn.
    func testARunRestartsAfterABreak() {
        let r = read([0: 20, 1: 20, 3: 5, 4: 20], today: 5)
        XCTAssertEqual(r.current, 2)
        XCTAssertEqual(r.best, 2)
        XCTAssertEqual(r.week[2].day, .missed)
    }

    func testFourHoursMakeAWornDay() {
        XCTAssertEqual(read([0: 20, 1: 4], today: 2).current, 2)
        XCTAssertEqual(read([0: 20, 1: 3.9], today: 2).current, 0)
    }
}
