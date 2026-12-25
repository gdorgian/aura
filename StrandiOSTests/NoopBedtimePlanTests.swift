#if os(iOS)
import StrandAnalytics
import XCTest
@testable import NOOP_Staging

/// The bedtime tile, its sheet, the evening notes and Biscuit's evening line all count back from
/// `bedtimePlan`, which reads the coming night's need, not the baseline.
final class NoopBedtimePlanTests: XCTestCase {

    private func night(day: String, end: Date) -> NoopRestRecord.Night {
        NoopRestRecord.Night(dayKey: day, weekdayLetter: "F", longDate: "", shortDate: "",
                             endDate: end, asleepMin: 420, window: "",
                             stages: .init(deep: 0, rem: 0, light: 420, awake: 0),
                             slices: nil, axis: nil)
    }

    func testBedtimeCountsBackTheComingNightsNeed() throws {
        let wake = try XCTUnwrap(Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()))
        let last = night(day: Repository.localDayKey(wake), end: wake)
        var day = NoopDayRecord()
        day.rest = NoopRestRecord(phase: .ready, slots: Array(repeating: nil, count: 6) + [last], latest: last,
                                  needMin: 480, needNights: 40)
        day.rest.planNeedMin = 541
        let plan = try XCTUnwrap(NoopTodayTileSheet.bedtimePlan(day: day))
        XCTAssertEqual(plan.need, 541, "the need the ring will measure the night against, not the 8 h base")
        XCTAssertEqual(plan.wake, 7 * 60)
        XCTAssertEqual(plan.bed, 7 * 60 + 1440 - 541, "22:59: wake minus the coming night's need")
    }

    /// The tile, the alarm row and what Nutrition reads give one time: with an alarm, without, moved and turned off.
    @MainActor func testEveryPlaceSaysTheSameBedtime() throws {
        let cal = Calendar.current
        let midnight = cal.startOfDay(for: Date())
        func at(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(cal.date(bySettingHour: hour, minute: 0, second: 0, of: XCTUnwrap(cal.date(byAdding: .day, value: day, to: midnight))))
        }
        let woke = try at(0, 7), now = try at(0, 20)
        let last = night(day: Repository.localDayKey(woke), end: woke)
        var day = NoopDayRecord()
        day.rest = NoopRestRecord(phase: .ready, slots: Array(repeating: nil, count: 6) + [last], latest: last,
                                  needMin: 480, needNights: 40)
        day.rest.planNeedMin = 480
        let row = EveningPlan.Night(day: day)
        for (alarm, bed) in [(nil, 23 * 60), (try at(1, 6), 22 * 60), (try at(1, 5), 21 * 60), (nil, 23 * 60)] as [(Date?, Int)] {
            let tile = try XCTUnwrap(NoopTodayTileSheet.bedtimePlan(day: day, alarm: alarm, now: now))
            XCTAssertEqual(tile.bed, bed)
            XCTAssertEqual(tile.alarm, alarm)
            let shown = try XCTUnwrap(row.tonight(alarm: alarm, now: now)).at
            XCTAssertEqual(cal.component(.hour, from: shown) * 60 + cal.component(.minute, from: shown), bed, "the alarm row and `TonightBed`")
        }
    }

    /// Eight hours slept is no short night, even when debt and strain raised that night's own need.
    @MainActor func testARaisedNeedMakesNoShortNight() throws {
        let wake = try XCTUnwrap(Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()))
        let key = Repository.localDayKey(wake)
        func groggyFor(asleep: Double) throws -> TimeInterval {
            let last = NoopRestRecord.Night(dayKey: key, weekdayLetter: "F", longDate: "", shortDate: "", endDate: wake, asleepMin: asleep,
                                            window: "", stages: .init(deep: 0, rem: 0, light: asleep, awake: 0), slices: nil, axis: nil)
            var day = NoopDayRecord()
            day.rest = NoopRestRecord(phase: .ready, slots: Array(repeating: nil, count: 6) + [last], latest: last, needMin: 480, needNights: 40)
            day.rest.current = last
            day.rest.nightNeedMinByDay = [key: 560]
            day.ribbonSleep = .init(start: wake.addingTimeInterval(-asleep * 60), end: wake)
            return try XCTUnwrap(NoopEnergyLevel.ahead(record: day, naps: [], now: wake.addingTimeInterval(3600))).groggyUntil.timeIntervalSince(wake)
        }
        XCTAssertEqual(try groggyFor(asleep: 480), 30 * 60)
        XCTAssertEqual(try groggyFor(asleep: 360), 90 * 60)
    }
}
#endif
