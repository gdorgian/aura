import XCTest
@testable import NOOP_Staging

/// Which days a plan lands on, and where its time falls (`NoopPlan`).
final class NoopPlanTests: XCTestCase {
    /// 2026-11-09 is a Monday.
    private func plan(_ repeats: NoopPlan.Repeat, from day: String = "2026-11-09") -> NoopPlan {
        NoopPlan(title: "Sauna", item: "sauna", day: day, minute: 18 * 60, length: 20, repeats: repeats)
    }

    func testOnceIsOnItsDayOnly() {
        let p = plan(.once)
        XCTAssertTrue(p.occurs(on: "2026-11-09"))
        XCTAssertFalse(p.occurs(on: "2026-11-10"))
        XCTAssertFalse(p.occurs(on: "2026-11-08"))
    }

    func testRepeatsNeverStartBeforeTheFirstDay() {
        XCTAssertFalse(plan(.daily).occurs(on: "2026-11-08"))
        XCTAssertTrue(plan(.daily).occurs(on: "2026-11-20"))
    }

    func testWeekdaysSkipTheWeekend() {
        let p = plan(.weekdays)
        XCTAssertTrue(p.occurs(on: "2026-11-13"), "Friday")
        XCTAssertFalse(p.occurs(on: "2026-11-14"), "Saturday")
        XCTAssertFalse(p.occurs(on: "2026-11-15"), "Sunday")
        XCTAssertTrue(p.occurs(on: "2026-11-16"), "Monday")
    }

    func testWeeklyKeepsItsWeekday() {
        let p = plan(.weekly)
        XCTAssertTrue(p.occurs(on: "2026-11-16"))
        XCTAssertFalse(p.occurs(on: "2026-11-17"))
    }

    func testASkippedDayIsLeftOut() {
        var p = plan(.daily)
        p.skippedDays = ["2026-11-11"]
        XCTAssertFalse(p.occurs(on: "2026-11-11"))
        XCTAssertTrue(p.occurs(on: "2026-11-12"))
    }

    func testChangingOneDayLeavesTheOthers() {
        var p = plan(.daily)
        p.doneDays = ["2026-11-09", "2026-11-10"]
        p.logged = ["2026-11-09": "a", "2026-11-10": "b"]
        var next = p
        next.minute = 20 * 60
        let split = p.changing("2026-11-10", to: next)
        XCTAssertFalse(split.rest.occurs(on: "2026-11-10"), "Tuesday is its own plan now")
        XCTAssertTrue(split.rest.occurs(on: "2026-11-09"))
        XCTAssertTrue(split.rest.occurs(on: "2026-11-11"))
        XCTAssertEqual(split.rest.minute, 18 * 60)
        XCTAssertEqual(split.rest.repeats, .daily)
        XCTAssertNotEqual(split.day.id, p.id)
        XCTAssertEqual(split.day.minute, 20 * 60)
        XCTAssertTrue(split.day.occurs(on: "2026-11-10"))
        XCTAssertFalse(split.day.occurs(on: "2026-11-11"))
        XCTAssertFalse(split.day.occurs(on: "2026-11-17"))
        // Its tick and the entry it wrote move with it, so it is not logged a second time.
        XCTAssertEqual(split.day.doneDays, ["2026-11-10"])
        XCTAssertEqual(split.day.logged, ["2026-11-10": "b"])
        XCTAssertEqual(split.rest.doneDays, ["2026-11-09"])
        XCTAssertEqual(split.rest.logged, ["2026-11-09": "a"])
    }

    func testStartAndEndFallOnTheDay() {
        let p = plan(.once)
        let midnight = Int(NoopPlan.date("2026-11-09")!.timeIntervalSince1970)
        XCTAssertEqual(p.start(on: "2026-11-09"), midnight + 18 * 3600)
        XCTAssertEqual(p.end(on: "2026-11-09"), midnight + 18 * 3600 + 20 * 60)
        var untimed = p
        untimed.minute = nil
        XCTAssertNil(untimed.start(on: "2026-11-09"))
    }

    func testInTenMinutesOutlivesAFreshWeekUntilItsPlanIsDone() {
        var p = plan(.daily)
        let later = "plan-\(p.id)-2026-11-10-later", start = "plan-\(p.id)-2026-11-10-0"
        XCTAssertEqual(NoopPlanAlerts.replaced([later, start, "noop.water"], plans: [p]), [start])
        p.doneDays = ["2026-11-10"]
        XCTAssertEqual(NoopPlanAlerts.replaced([later], plans: [p]), [later], "done: nothing left to remind")
        XCTAssertEqual(NoopPlanAlerts.replaced([later], plans: []), [later], "its plan is gone")
    }

    func testTheLaterNoticeSaysWhereThePlanStands() {
        let clock = Date(timeIntervalSince1970: 10_000).formatted(date: .omitted, time: .shortened)
        XCTAssertTrue(NoopPlanAlerts.laterBody(start: 10_000, end: 11_200, at: 9_700).contains("5"))
        XCTAssertNotEqual(NoopPlanAlerts.laterBody(start: 10_000, end: 11_200, at: 10_600),
                          NoopPlanAlerts.laterBody(start: 10_000, end: 10_000, at: 10_600))
        XCTAssertTrue(NoopPlanAlerts.laterBody(start: 10_000, end: 10_000, at: 10_600).contains(clock))
    }

    func testOldSavesWithoutAnIconStillLoad() throws {
        let json = #"[{"id":"6F1E2C1A-0000-4000-8000-000000000001","title":"Call","day":"2026-11-09","repeats":"once","alerts":[],"doneDays":[],"skippedDays":[],"logged":{}}]"#
        let plans = try JSONDecoder().decode([NoopPlan].self, from: Data(json.utf8))
        XCTAssertEqual(plans.first?.title, "Call")
        XCTAssertNil(plans.first?.minute)
    }
}
