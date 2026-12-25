import XCTest
@testable import StrandAnalytics

/// Two years against published calendars: OrthodoxWiki's table of movable dates and the OCA's list of fasts, the
/// United States Conference of Catholic Bishops' calendars, and the Umm al-Qura dates as published for Saudi Arabia.
final class FastCalendarTests: XCTestCase {
    private func check(_ c: FastCalendar, _ day: String, _ fast: FastCalendar.Fast, _ first: String, _ last: String,
                       _ days: Int, line: UInt = #line) {
        let p = c.fast(on: day)
        XCTAssertEqual(p?.fast, fast, line: line)
        XCTAssertEqual(p?.first, first, line: line)
        XCTAssertEqual(p?.last, last, line: line)
        XCTAssertEqual(p?.days, days, line: line)
    }

    func testOrthodox2026And2027() {
        // Pascha 12 April 2026 and 2 May 2027.
        check(.orthodox, "2026-03-01", .greatLent, "2026-02-23", "2026-04-11", 48)
        check(.orthodox, "2027-05-01", .greatLent, "2027-03-15", "2027-05-01", 48)
        check(.orthodox, "2026-06-10", .apostles, "2026-06-08", "2026-06-28", 21)
        check(.orthodox, "2027-06-28", .apostles, "2027-06-28", "2027-06-28", 1)
        for y in [2026, 2027] {
            check(.orthodox, "\(y)-08-05", .dormition, "\(y)-08-01", "\(y)-08-14", 14)
            check(.orthodox, "\(y)-12-01", .nativity, "\(y)-11-15", "\(y)-12-24", 40)
            check(.orthodox, "\(y)-01-05", .theophanyEve, "\(y)-01-05", "\(y)-01-05", 1)
            check(.orthodox, "\(y)-08-29", .beheading, "\(y)-08-29", "\(y)-08-29", 1)
            check(.orthodox, "\(y)-09-14", .cross, "\(y)-09-14", "\(y)-09-14", 1)
        }
    }

    func testOldCalendar() {
        check(.orthodoxOld, "2026-06-30", .apostles, "2026-06-08", "2026-07-11", 34)
        check(.orthodoxOld, "2027-07-01", .apostles, "2027-06-28", "2027-07-11", 14)
        check(.orthodoxOld, "2026-08-20", .dormition, "2026-08-14", "2026-08-27", 14)
        check(.orthodoxOld, "2027-01-02", .nativity, "2026-11-28", "2027-01-06", 40)
        check(.orthodoxOld, "2027-01-18", .theophanyEve, "2027-01-18", "2027-01-18", 1)
        check(.orthodoxOld, "2026-02-23", .greatLent, "2026-02-23", "2026-04-11", 48)
    }

    func testFastFreeWeeksAndWeeklyDays() {
        XCTAssertEqual(FastCalendar.orthodox.fast(on: "2026-10-14")?.fast, .wednesday)
        XCTAssertEqual(FastCalendar.orthodox.fast(on: "2026-10-16")?.fast, .friday)
        XCTAssertNil(FastCalendar.orthodox.fast(on: "2026-10-15"))
        // Bright Week, the week after Pentecost, after Christmas, and the week of the Publican and the Pharisee.
        for free in ["2026-04-12", "2026-04-15", "2026-04-17", "2026-06-03", "2026-06-05", "2026-12-25", "2026-12-30",
                     "2027-01-01", "2026-02-04", "2026-02-06", "2027-02-24", "2027-05-05", "2027-06-23"] {
            XCTAssertNil(FastCalendar.orthodox.fast(on: free), free)
        }
    }

    func testAYearWithNoApostlesFast() {
        // Pascha 5 May 2024: the fast would begin after it ends.
        XCTAssertNil(FastCalendar.orthodox.fast(on: "2024-06-29"))
        XCTAssertEqual(FastCalendar.orthodox.next(after: "2024-05-05")?.fast, .dormition)
    }

    func testCatholic2026And2027() {
        check(.catholic, "2026-02-18", .ashWednesday, "2026-02-18", "2026-02-18", 1)
        check(.catholic, "2026-04-03", .goodFriday, "2026-04-03", "2026-04-03", 1)
        check(.catholic, "2027-02-10", .ashWednesday, "2027-02-10", "2027-02-10", 1)
        check(.catholic, "2027-03-26", .goodFriday, "2027-03-26", "2027-03-26", 1)
        let fridays = (0..<365).filter { FastCalendar.catholic.fast(on: FastCalendar.key(FastCalendar.number("2026-01-01")! + $0))?.fast == .lentFriday }
        XCTAssertEqual(fridays.count, 6)
        XCTAssertNil(FastCalendar.catholic.fast(on: "2026-04-10"))
    }

    func testRamadanAndItsMove() {
        XCTAssertEqual(FastCalendar.ramadan.fast(on: "2026-02-18")?.day, 1)
        XCTAssertNil(FastCalendar.ramadan.fast(on: "2026-02-17"))
        check(.ramadan, "2027-02-20", .ramadan, "2027-02-08", "2027-03-08", 29)
        XCTAssertEqual(FastCalendar.ramadan.fast(on: "2028-01-28")?.day, 1)
        // A country that starts a day later moves the whole month.
        let late = FastCalendar.ramadan.fast(on: "2027-03-09", shift: 1)
        XCTAssertEqual(late?.first, "2027-02-09")
        XCTAssertEqual(late?.last, "2027-03-09")
        XCTAssertEqual(late?.day, 29)
        XCTAssertNil(FastCalendar.ramadan.fast(on: "2027-02-08", shift: 1))
        XCTAssertEqual(FastCalendar.ramadan.fast(on: "2027-02-07", shift: -1)?.day, 1)
    }

    func testNext() {
        XCTAssertEqual(FastCalendar.orthodox.next(after: "2026-12-24")?.fast, .theophanyEve)
        XCTAssertEqual(FastCalendar.catholic.next(after: "2026-12-24")?.first, "2027-02-10")
        XCTAssertEqual(FastCalendar.ramadan.next(after: "2026-12-24", shift: 1)?.first, "2027-02-09")
        XCTAssertNil(FastCalendar.ramadan.fast(on: "nonsense"))
    }
}
