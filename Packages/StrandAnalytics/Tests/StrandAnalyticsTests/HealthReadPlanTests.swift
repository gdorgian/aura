import XCTest
@testable import StrandAnalytics

final class HealthReadPlanTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()
    private lazy var now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15))!
    private func day(_ back: Int, hour: Int = 0, minute: Int = 0) -> Date {
        cal.date(byAdding: DateComponents(day: -back, hour: hour, minute: minute), to: cal.startOfDay(for: now))!
    }
    private func plan() -> HealthReadPlan {
        HealthReadPlan(wholeAt: Int(day(0, hour: 8).timeIntervalSince1970), timeZone: "Europe/Athens", stamp: 7)
    }
    private func reach(_ p: HealthReadPlan, stamp: Int? = 7, at: Date? = nil) -> HealthReadPlan.Reach {
        p.reach(now: at ?? now, windowStart: day(30), storeStamp: stamp, calendar: cal)
    }

    func testNothingNewReadsYesterdayAndToday() {
        XCTAssertEqual(reach(plan()), .days(read: day(1), write: day(0)))
    }

    func testANewSampleTodayReadsTheSame() {
        var p = plan()
        p.note(oldest: Int(day(0, hour: 12).timeIntervalSince1970), removed: false)
        XCTAssertEqual(reach(p), .days(read: day(1), write: day(0)))
    }

    func testAnOldEditAndALateEntryAreReadFromTheirDay() {
        var p = plan()
        p.note(oldest: Int(day(12, hour: 9).timeIntervalSince1970), removed: false)
        p.note(oldest: Int(day(2, hour: 9).timeIntervalSince1970), removed: false)
        XCTAssertEqual(reach(p), .days(read: day(13), write: day(12)), "the oldest one decides, and a later look keeps it")
    }

    func testAWeighInOlderThanTheWindowReadsEverything() {
        var p = plan()
        p.note(oldest: Int(day(400).timeIntervalSince1970), removed: false)
        XCTAssertEqual(reach(p), .whole)
    }

    func testADeletionReadsEverything() {
        var p = plan()
        p.note(oldest: nil, removed: true)
        p.note(oldest: nil, removed: false)
        XCTAssertEqual(reach(p), .whole, "and a later look does not forget it")
    }

    func testAurasOwnWriteIsNoDeletion() {
        var p = plan()
        p.note(oldest: Int(day(5, hour: 9).timeIntervalSince1970), removed: true, ownWrite: true)
        XCTAssertEqual(reach(p), .days(read: day(6), write: day(5)), "what another app added meanwhile still counts")
        p.note(oldest: nil, removed: true)
        p.note(oldest: nil, removed: true, ownWrite: true)
        XCTAssertEqual(reach(p), .whole, "a deletion seen before the write stays")
    }

    func testASampleJustAfterMidnightReadsTheDayBefore() {
        var p = plan()
        p.note(oldest: Int(day(3, minute: 5).timeIntervalSince1970), removed: false)
        XCTAssertEqual(reach(p), .days(read: day(5), write: day(4)))
    }

    func testOnceADayAnotherStoreAndAnotherTimeZoneReadEverything() {
        XCTAssertEqual(reach(plan(), at: day(-1, hour: 9)), .whole)
        XCTAssertEqual(reach(plan(), at: day(1)), .whole, "a clock set back")
        XCTAssertEqual(reach(plan(), stamp: nil), .whole)
        XCTAssertEqual(reach(plan(), stamp: 6), .whole)
        cal.timeZone = TimeZone(identifier: "Asia/Tbilisi")!
        XCTAssertEqual(reach(plan()), .whole)
    }

    func testAfterAReadTheChangesAreDone() {
        var p = plan()
        p.note(oldest: Int(day(12).timeIntervalSince1970), removed: true)
        let part = p.after(whole: false, now: now, stamp: 8, timeZone: "Europe/Athens")
        XCTAssertEqual(part.wholeAt, p.wholeAt, "a short read does not put off the daily whole one")
        XCTAssertEqual(reach(part, stamp: 8), .days(read: day(1), write: day(0)))
        XCTAssertEqual(p.after(whole: true, now: now, stamp: 8, timeZone: "Europe/Athens").wholeAt, Int(now.timeIntervalSince1970))
    }
}
