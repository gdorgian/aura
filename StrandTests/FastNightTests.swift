import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// A08 (accuracy audit, 19 Dec 2026): a food gap ends at every meal, and a fast belongs to the night it overlaps,
/// the same night on the Fasting page, in Insights and in Experiments.
final class FastNightTests: XCTestCase {

    private func ts(_ day: Int, _ hour: Int) -> Int {
        let d = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        return Int(d.timeIntervalSince1970)
    }

    private func meal(_ id: String, _ start: Int) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: FoodLog.item, day: "2026-12-14", start: start, amount: 600,
                    answer: true, source: "sheet", createdAt: start)
    }

    private func sleep(_ start: Int, _ end: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
    }

    /// A08.1: three meals 12 hours apart are two 12-hour gaps, never one 24-hour fast.
    func testThreeMealsTwelveHoursApartAreTwoGaps() {
        let start = ts(14, 8)
        let entries = [meal("m-food-1", start), meal("m-food-2", start + 12 * 3600), meal("m-food-3", start + 24 * 3600)]
        var foods: [String: FoodLogRow] = [:]
        for e in entries {
            foods[e.id] = FoodLogRow(id: e.id, deviceId: LogBook.deviceId, name: "Meal", source: "manual",
                                     nutrients: Nutrients([.energy: 600]), createdAt: 0)
        }
        let h = FastLog.history(entries: entries, foods: foods, rule: .clean, now: start + 30 * 3600, days: 7)
        XCTAssertEqual(h.map(\.hours), [12, 12])
    }

    /// A08.2: Monday 20:00 to Tuesday 12:00 covers Monday night, whose record is Tuesday's.
    func testAFastBelongsToTheNightItOverlaps() throws {
        let long = FastLog.Past(start: ts(14, 20), end: ts(15, 12), started: false)
        let short = FastLog.Past(start: ts(15, 20), end: ts(16, 8), started: false)
        let sleeps = [sleep(ts(14, 23), ts(15, 7)), sleep(ts(15, 23), ts(16, 7))]
        XCTAssertEqual(FastLog.wakeDay(of: long, sleeps: sleeps), "2026-12-15")
        XCTAssertEqual(FastLog.wakeDay(of: short, sleeps: sleeps), "2026-12-16")
        XCTAssertNil(FastLog.wakeDay(of: FastLog.Past(start: ts(15, 8), end: ts(15, 20), started: false), sleeps: sleeps),
                     "a daytime gap covers no night")

        // Insights keys a habit by its evening and reads the next morning: Monday, then Tuesday's Charge of 42.
        let input = try XCTUnwrap(PersonalInsightsStore.fastInput(history: [long, short], goalHours: 16, sleeps: sleeps))
        XCTAssertEqual(input.withDays, ["2026-12-14"])
        XCTAssertEqual(input.controlDays, ["2026-12-15"])
        let charge = ["2026-12-15": 42.0, "2026-12-16": 88.0]
        XCTAssertEqual(input.withDays.compactMap { CorrelationEngine.shiftDay($0, by: 1) }.compactMap { charge[$0] }, [42])

        // The Fasting page compares the same night, and only against nights after a shorter fast.
        func metric(_ day: String, _ recovery: Double) -> DailyMetric {
            DailyMetric(day: day, totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: nil, avgHrv: nil, recovery: recovery, strain: nil, exerciseCount: nil)
        }
        let split = FastLog.nightSplit(history: [long, short], days: [metric("2026-12-15", 42), metric("2026-12-16", 88),
                                                                       metric("2026-12-17", 70)],
                                       goalHours: 16, sleeps: sleeps)
        XCTAssertEqual(split.with.map(\.day), ["2026-12-15"])
        XCTAssertEqual(split.without.map(\.day), ["2026-12-16"], "a night with no fast logged is on neither side")
    }
}
