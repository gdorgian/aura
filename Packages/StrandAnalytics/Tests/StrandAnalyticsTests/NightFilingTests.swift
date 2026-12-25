import XCTest
@testable import StrandAnalytics

/// Every case speaks of the night woken from on Wednesday 9 Dec, kept under Tuesday 8 Dec.
final class NightFilingTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()

    private func at(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    private func evening(_ moment: String, last: (String, String)?, usual: Int? = 7 * 60) -> String {
        NightFiling.evening(for: at(moment), last: last.map { (day: $0.0, wake: at($0.1)) }, usualWake: usual, calendar: calendar)
    }

    private let landed = ("2026-12-09", "2026-12-09 07:05")
    private let before = ("2026-12-08", "2026-12-08 07:00")

    func testDuringTheNightAfterMidnight() {
        XCTAssertEqual(evening("2026-12-09 03:00", last: before), "2026-12-08")
        XCTAssertEqual(evening("2026-12-08 23:40", last: before), "2026-12-08")
    }

    func testTheMorningAfterWithAndWithoutTheNightSynced() {
        XCTAssertEqual(evening("2026-12-09 08:00", last: landed), "2026-12-08")
        XCTAssertEqual(evening("2026-12-09 08:00", last: before), "2026-12-08", "not synced yet")
        XCTAssertEqual(evening("2026-12-09 06:00", last: before), "2026-12-08", "up early, not synced yet")
        XCTAssertEqual(evening("2026-12-09 16:00", last: landed), "2026-12-08")
        XCTAssertEqual(evening("2026-12-09 16:00", last: before), "2026-12-08")
    }

    func testTheNextNightIsItsOwn() {
        XCTAssertEqual(evening("2026-12-09 23:00", last: landed), "2026-12-09")
        XCTAssertEqual(evening("2026-12-10 02:00", last: landed), "2026-12-09")
    }

    func testSleepingByDay() {
        // Asleep 08:00 to 15:00 on 9 Dec, up through the night.
        let slept = ("2026-12-09", "2026-12-09 15:00"), prior = ("2026-12-08", "2026-12-08 15:05")
        XCTAssertEqual(evening("2026-12-09 11:00", last: prior, usual: 15 * 60), "2026-12-08", "in the middle of it")
        XCTAssertEqual(evening("2026-12-09 16:00", last: slept, usual: 15 * 60), "2026-12-08")
        XCTAssertEqual(evening("2026-12-10 01:00", last: slept, usual: 15 * 60), "2026-12-08", "on the next shift")
        XCTAssertEqual(evening("2026-12-10 09:00", last: slept, usual: 15 * 60), "2026-12-09", "asleep again")
    }

    func testNoNightOnRecord() {
        XCTAssertEqual(evening("2026-12-09 08:00", last: nil, usual: nil), "2026-12-08")
        XCTAssertEqual(evening("2026-12-09 03:00", last: nil, usual: nil), "2026-12-08")
        XCTAssertEqual(evening("2026-12-09 23:00", last: ("2026-12-01", "2026-12-01 07:00"), usual: nil), "2026-12-09")
    }

    func testTheWakeIsTheNightsAndNotANaps() {
        let night = (start: at("2026-12-08 23:30"), end: at("2026-12-09 07:00"))
        XCTAssertEqual(NightFiling.wake(of: [night, (at("2026-12-09 17:00"), at("2026-12-09 18:00"))]), night.end)
        XCTAssertEqual(NightFiling.wake(of: [(at("2026-12-09 04:00"), at("2026-12-09 07:30")), (at("2026-12-08 23:00"), at("2026-12-09 03:20"))]),
                       at("2026-12-09 07:30"), "a night in two parts")
        XCTAssertNil(NightFiling.wake(of: [(at("2026-12-09 14:00"), at("2026-12-09 15:00"))]))
        XCTAssertNil(NightFiling.wake(of: []))
    }
}
