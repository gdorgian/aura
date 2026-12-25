import XCTest
@testable import NOOP_Staging

/// Days gone by, each against the strain target its own recovery gave it.
final class StrainDaysTests: XCTestCase {
    private func day(_ recovery: Double?, _ strain: Double?, today: Bool = false, key: String = "2026-12-24") -> NoopStrainDay {
        NoopStrainDay(key: key, recovery: recovery, strain: strain, isToday: today)
    }

    func testTheTargetIsTheOneTheRingDraws() {
        for recovery in [0.0, 29, 67, 100] {
            XCTAssertEqual(day(recovery, 50).target, StrainTargetNotifier.auraTarget(recovery: recovery))
            var rings = NoopRingValues()
            rings.recovery = recovery
            XCTAssertEqual(day(recovery, 50).target!.lowerBound / 100, rings.strainTarget!.lowerBound, accuracy: 1e-9)
        }
        XCTAssertNil(day(nil, 50).target)
    }

    func testTheVerdict() {
        let target = StrainTargetNotifier.auraTarget(recovery: 60)!
        XCTAssertEqual(day(60, target.lowerBound).verdict, .inside)
        XCTAssertEqual(day(60, target.upperBound).verdict, .inside)
        XCTAssertEqual(day(60, target.upperBound + 0.1).verdict, .over)
        XCTAssertEqual(day(60, target.lowerBound - 0.1).verdict, .under)
        // Today can still get there; over is over.
        XCTAssertNil(day(60, target.lowerBound - 0.1, today: true).verdict)
        XCTAssertEqual(day(60, target.upperBound + 0.1, today: true).verdict, .over)
        XCTAssertNil(day(nil, 90).verdict)
        XCTAssertNil(day(60, nil).verdict)
        XCTAssertEqual(day(60, target.lowerBound).past, 0)
    }

    func testDaysTakeTheirRowsAndTheRingsOfTheLast() {
        let days = NoopStrainDay.days(["a", "b", "c"], rows: [("a", 50, 40), ("c", 70, 20), ("z", 1, 1)], now: (nil, 33), isToday: true)
        XCTAssertEqual(days, [day(50, 40, key: "a"), day(nil, nil, key: "b"), day(70, 33, today: true, key: "c")])
    }

    func testTheKeys() {
        let calendar = Calendar.current, last = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12))!
        XCTAssertEqual(NoopStrainDay.week(to: last), ["2026-02-24", "2026-02-25", "2026-02-26", "2026-02-27", "2026-02-28", "2026-03-01", "2026-03-02"])
        XCTAssertEqual(NoopStrainDay.month(to: last), ["2026-03-01", "2026-03-02"])
    }

    func testTheWeek() {
        XCTAssertTrue(NoopStrainWeek([day(nil, nil)]).isEmpty)
        XCTAssertEqual(NoopStrainWeek([day(60, 10, today: true)]).judged, 0)
        let ends = StrainTargetNotifier.auraTarget(recovery: 60)!, low = StrainTargetNotifier.auraTarget(recovery: 20)!
        let week = NoopStrainWeek([day(60, ends.lowerBound), day(60, ends.upperBound + 5, key: "x"), day(20, low.upperBound + 20, key: "y"), day(nil, 90), day(60, 0, today: true)])
        XCTAssertEqual(week.judged, 3)
        XCTAssertEqual(week.inside, 1)
        XCTAssertEqual(week.furthest?.key, "y")
        XCTAssertTrue(week.furthestWasLowest)
        XCTAssertNil(NoopStrainWeek([day(60, ends.lowerBound)]).furthest)
    }

    func testTheMonthsCorners() {
        let hard = NoopStrainDay.hard
        let month = NoopStrainMonth([day(66.9, hard), day(20, 95), day(67, hard), day(67, hard - 0.1), day(20, 5), day(nil, 90), day(90, nil)])
        XCTAssertEqual(month.days.count, 5)
        XCTAssertEqual([month.hardTired, month.hardReady, month.easyTired, month.easyReady], [2, 1, 1, 1])
        // 20 % asked for far less; 66.9 % at the edge of a hard day did not.
        XCTAssertEqual(month.past, 1)
        XCTAssertTrue(NoopStrainMonth([]).days.isEmpty)
    }
}
