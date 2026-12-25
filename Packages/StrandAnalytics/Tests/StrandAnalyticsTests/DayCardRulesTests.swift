import XCTest
@testable import StrandAnalytics

final class DayCardRulesTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testTheNextPlannedSession() {
        let times = [at(22, 9), at(22, 19), at(22, 18)]
        let next = DayCardRules.nextPlan(times, now: at(22, 12))
        XCTAssertEqual(next?.index, 2)
        XCTAssertEqual(next?.opens, at(22, 16, 30))
        XCTAssertNil(DayCardRules.nextPlan(times, now: at(22, 19)))
    }

    func testJustFinishedLastsAnHourAndAHalf() {
        XCTAssertTrue(DayCardRules.justFinished(end: at(22, 18), now: at(22, 19, 29)))
        XCTAssertFalse(DayCardRules.justFinished(end: at(22, 18), now: at(22, 19, 30)))
        XCTAssertFalse(DayCardRules.justFinished(end: at(22, 18), now: at(22, 17)))
    }
}
