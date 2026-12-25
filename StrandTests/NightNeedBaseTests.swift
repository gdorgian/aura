import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// Each night's base sleep need is learned from the 90 days before it (2026-11-13), so later nights never move it.
final class NightNeedBaseTests: XCTestCase {

    private func nights(_ hours: Double, from day: String, count: Int) -> [(day: String, hours: Double)] {
        (0..<count).map { (day: ChargeBaselines.dayKey(day, plus: $0)!, hours: hours) }
    }

    func testABaseUsesOnlyEarlierNights() {
        let early = nights(7, from: "2026-06-01", count: 30)        // June: 7 h nights
        let late = nights(9, from: "2026-07-01", count: 30)         // July: 9 h nights
        let june30 = IntelligenceEngine.baseNeedMinutesByDay(days: ["2026-07-01"], nights: early, age: 35,
                                                             manualMinutes: nil)
        let withLater = IntelligenceEngine.baseNeedMinutesByDay(days: ["2026-07-01"], nights: early + late, age: 35,
                                                                manualMinutes: nil)
        XCTAssertEqual(june30, withLater, "July's longer nights do not reach back into the night of 1 July")
        let august = IntelligenceEngine.baseNeedMinutesByDay(days: ["2026-08-01"], nights: early + late, age: 35,
                                                             manualMinutes: nil)
        XCTAssertGreaterThan(try XCTUnwrap(august["2026-08-01"]), try XCTUnwrap(june30["2026-07-01"]),
                             "a later night learns from the longer July")
    }

    func testAHandSetNeedLeavesEveryNightOnIt() {
        XCTAssertTrue(IntelligenceEngine.baseNeedMinutesByDay(days: ["2026-07-01"], nights: nights(7, from: "2026-06-01", count: 30),
                                                              age: 35, manualMinutes: 450).isEmpty)
    }

    // MARK: The coming night's plan

    private let rows: [(day: String, totalSleepMin: Double?)] =
        [("2026-07-01", 420), ("2026-07-02", 390), ("2026-07-03", 450)]
    private let evening = Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 3, hour: 21))!
    private let adjust = SleepNeed.nightAdjustments(strainByDay: ["2026-07-03": 65], napMinByDay: ["2026-07-03": 20])

    /// The pass plans the night after the newest one with the base and debt that night will be scored with.
    func testThePlannedNightIsTheNeedItWillBeScoredWith() throws {
        let history = nights(8.5, from: "2026-05-01", count: 60)
        let planned = try XCTUnwrap(IntelligenceEngine.plannedNight(series: rows, adjustMinByDay: adjust, baseMinutes: 480,
                                                                    nights: history, age: 35, manualMinutes: nil,
                                                                    cycle: .init([]), now: evening))
        XCTAssertEqual(planned.day, "2026-07-04")
        let base = try XCTUnwrap(IntelligenceEngine.baseNeedMinutesByDay(days: ["2026-07-04"], nights: history, age: 35,
                                                                         manualMinutes: nil)["2026-07-04"])
        let scored = SleepNeed.nightNeedHours(series: rows + [("2026-07-04", 400)], baseMinutes: 480,
                                              adjustMinByDay: adjust, baseMinutesByDay: ["2026-07-04": base])
        XCTAssertEqual(planned.needMinutes, try XCTUnwrap(scored["2026-07-04"]) * 60, accuracy: 1e-9)
    }

    /// With a need set by hand the plan starts from it, and the day's strain and the debt still go on top.
    func testAHandSetNeedIsThePlansBase() throws {
        let planned = try XCTUnwrap(IntelligenceEngine.plannedNight(series: rows, adjustMinByDay: adjust, baseMinutes: 450,
                                                                    nights: nights(9, from: "2026-05-01", count: 60),
                                                                    age: 35, manualMinutes: 450, cycle: .init([]), now: evening))
        let scored = SleepNeed.nightNeedHours(series: rows + [("2026-07-04", 400)], baseMinutes: 450, adjustMinByDay: adjust)
        XCTAssertEqual(planned.needMinutes, try XCTUnwrap(scored["2026-07-04"]) * 60, accuracy: 1e-9)
        XCTAssertGreaterThan(planned.needMinutes, 450 + SleepNeed.strainAddOn(strain: 65) - 20)
    }

    /// Surfaces read the plan only while it is still for the coming night, in whole minutes; else the base.
    func testSurfacesReadOnlyACurrentPlan() throws {
        let days = rows.map { DailyMetric(day: $0.day, totalSleepMin: $0.totalSleepMin, efficiency: nil, deepMin: nil,
                                          remMin: nil, lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil,
                                          recovery: nil, strain: nil, exerciseCount: nil) }
        let current = AnalyticsEngine.Rest.PlannedNight(day: "2026-07-04", needMinutes: 540.6)
        XCTAssertEqual(SleepModel.planNeedMin(days: days, baseMin: 480, planned: current, cycle: .init([]), now: evening), 541)
        let stale = AnalyticsEngine.Rest.PlannedNight(day: "2026-07-03", needMinutes: 540.6)
        XCTAssertEqual(SleepModel.planNeedMin(days: days, baseMin: 480, planned: stale, cycle: .init([]), now: evening), 480)
        XCTAssertEqual(SleepModel.planNeedMin(days: days, baseMin: 480, planned: nil, cycle: .init([]), now: evening), 480)
    }

    /// A night worker still up at 05:00 plans the sleep right ahead, with the shift's strain in it (S42).
    func testThePlanKeepsTheShiftsStrainAfterFour() throws {
        func at(_ day: Int, _ hour: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))! }
        let sleep = CachedSleepSession(startTs: Int(at(14, 8).timeIntervalSince1970), endTs: Int(at(14, 15).timeIntervalSince1970),
                                       efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        let cycle = NoopCycleDay.Nights([sleep])
        let night = DailyMetric(day: "2026-11-14", totalSleepMin: 480, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: 100, exerciseCount: nil)
        let planned = try XCTUnwrap(IntelligenceEngine.plannedNight(
            series: [(day: night.day, totalSleepMin: night.totalSleepMin)],
            adjustMinByDay: SleepNeed.nightAdjustments(strainByDay: ["2026-11-14": 100]),
            baseMinutes: 480, nights: [], age: 35, manualMinutes: 480, cycle: cycle, now: at(15, 5)))
        XCTAssertEqual(planned.day, "2026-11-15")
        XCTAssertEqual(planned.needMinutes, 540, accuracy: 1e-9)
        XCTAssertEqual(SleepModel.planNeedMin(days: [night], baseMin: 480, planned: planned, cycle: cycle, now: at(15, 5)),
                       planned.needMinutes, accuracy: 1e-9)
    }
}
