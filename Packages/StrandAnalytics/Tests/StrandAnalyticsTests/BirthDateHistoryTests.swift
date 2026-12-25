import XCTest
@testable import StrandAnalytics

final class BirthDateHistoryTests: XCTestCase {
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testStateKeyIsTheUTCDay() {
        XCTAssertEqual(BirthDateHistory.stateKey(dateOfBirth: date("1994-12-12T10:00:00Z")), "1994-12-12")
        // Local midnight east of UTC is still the day before in UTC: one fixed key, whatever the zone.
        XCTAssertEqual(BirthDateHistory.stateKey(dateOfBirth: date("1994-12-11T22:00:00Z")), "1994-12-11")
    }

    func testTimeOfDayAloneDoesNotChangeTheKey() {
        XCTAssertEqual(BirthDateHistory.stateKey(dateOfBirth: date("1994-12-12T01:00:00Z")),
                       BirthDateHistory.stateKey(dateOfBirth: date("1994-12-12T23:00:00Z")))
    }

    func testMissingStateOnlyRecords() {
        XCTAssertEqual(BirthDateHistory.step(stored: nil, current: "1994-12-12", forced: false), .recordOnly)
    }

    func testChangedDateRewritesAndSameDateDoesNothing() {
        XCTAssertEqual(BirthDateHistory.step(stored: "1995-12-12", current: "1994-12-12", forced: false), .rewrite)
        XCTAssertEqual(BirthDateHistory.step(stored: "1994-12-12", current: "1994-12-12", forced: false), .nothing)
    }

    func testForcedRewritesWhateverIsStored() {
        XCTAssertEqual(BirthDateHistory.step(stored: "1994-12-12", current: "1994-12-12", forced: true), .rewrite)
        XCTAssertEqual(BirthDateHistory.step(stored: nil, current: "1994-12-12", forced: true), .rewrite)
    }

    func testFinishedWeekReadsSaturdayToFriday() {
        let w = BirthDateHistory.weekWindow(saturday: "2026-11-28", today: "2026-12-12")
        XCTAssertEqual(w?.from, "2026-11-28")
        XCTAssertEqual(w?.end, "2026-12-04")
    }

    func testRunningWeekReadsTheSevenDaysEndingToday() {
        let w = BirthDateHistory.weekWindow(saturday: "2026-12-05", today: "2026-12-09")
        XCTAssertEqual(w?.from, "2026-12-03")
        XCTAssertEqual(w?.end, "2026-12-09")
        let sat = BirthDateHistory.weekWindow(saturday: "2026-12-12", today: "2026-12-12")
        XCTAssertEqual(sat?.from, "2026-12-06")
        XCTAssertEqual(sat?.end, "2026-12-12")
    }

    func testFutureOrUnreadableWeekHasNoWindow() {
        XCTAssertNil(BirthDateHistory.weekWindow(saturday: "2026-12-19", today: "2026-12-12"))
        XCTAssertNil(BirthDateHistory.weekWindow(saturday: "bad", today: "2026-12-12"))
    }
}
