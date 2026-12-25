import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// A detox counts clean days from the log; a slip restarts the count and keeps the longest stretch.
final class DetoxLogTests: XCTestCase {
    private let now = 1_800_000_000
    private let day = 86_400

    private func row(_ id: String, _ item: String, _ start: Int, amount: Double? = nil, note: String? = nil, end: Int? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: "2027-01-15", start: start, end: end,
                    amount: amount, answer: true, source: "sheet", note: note, createdAt: start)
    }

    private func food(_ id: String, _ nutrient: Nutrient, _ value: Double) -> FoodLogRow {
        var n = Nutrients()
        n[nutrient] = value
        return FoodLogRow(id: id, deviceId: LogBook.deviceId, name: "x", source: "manual", nutrients: n, createdAt: 0)
    }

    private func detox(_ kind: DetoxLog.Kind, from start: Int, goal: Double = 30) -> LogEntryRow {
        detox(.kind(kind), from: start, goal: goal)
    }

    private func detox(_ target: DetoxLog.Target, from start: Int, goal: Double = 30) -> LogEntryRow {
        row("detox-\(target.key)", DetoxLog.item, start, amount: goal, note: target.key)
    }

    private func night(_ key: String, hrv: Double, rhr: Int, sleep: Double, recovery: Double) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil, restingHr: rhr, avgHrv: hrv,
                    recovery: recovery, strain: nil, exerciseCount: nil)
    }

    func testCleanDaysCountFromTheStart() {
        let states = DetoxLog.running(entries: [detox(.alcohol, from: now - 12 * day)], foods: [:], now: now)
        XCTAssertEqual(states.first?.days(now: now), 12)
        XCTAssertEqual(states.first?.slips, 0)
    }

    func testASlipRestartsTheCountAndKeepsTheLongest() {
        let entries = [detox(.alcohol, from: now - 25 * day), row("a", "alcohol", now - 6 * day)]
        let s = DetoxLog.running(entries: entries, foods: [:], now: now).first
        XCTAssertEqual(s?.days(now: now), 6)
        XCTAssertEqual(s?.longest, 19 * day)
        XCTAssertEqual(s?.slips, 1)
    }

    func testDecafIsNotASlip() {
        let entries = [detox(.caffeine, from: now - 10 * day), row("c", "coffee", now - 2 * day, amount: 3)]
        XCTAssertEqual(DetoxLog.running(entries: entries, foods: [:], now: now).first?.days(now: now), 10)
    }

    func testCoffeeAndCaffeinatedFoodAreSlips() {
        let entries = [detox(.caffeine, from: now - 10 * day), row("m-food-1", FoodLog.item, now - 3 * day, amount: 200)]
        let foods = ["m-food-1": food("m-food-1", .caffeine, 80)]
        XCTAssertEqual(DetoxLog.running(entries: entries, foods: foods, now: now).first?.days(now: now), 3)
        let coffee = [detox(.caffeine, from: now - 10 * day), row("c", "coffee", now - 1 * day, amount: 95)]
        XCTAssertEqual(DetoxLog.running(entries: coffee, foods: [:], now: now).first?.days(now: now), 1)
    }

    func testSugarCountsAddedSugarNotFruit() {
        let entries = [detox(.sugar, from: now - 9 * day),
                       row("m-food-1", FoodLog.item, now - 4 * day, amount: 90),
                       row("m-food-2", FoodLog.item, now - 2 * day, amount: 300)]
        let foods = ["m-food-1": food("m-food-1", .sugar, 18),          // an apple: sugar, none added
                     "m-food-2": food("m-food-2", .addedSugar, 22)]     // a cake
        XCTAssertEqual(DetoxLog.running(entries: entries, foods: foods, now: now).first?.days(now: now), 2)
    }

    func testSlipsBeforeTheStartDoNotCount() {
        let entries = [row("a", "alcohol", now - 20 * day), detox(.alcohol, from: now - 5 * day)]
        XCTAssertEqual(DetoxLog.running(entries: entries, foods: [:], now: now).first?.slips, 0)
    }

    func testAStoppedDetoxIsNotRunning() {
        var d = detox(.sugar, from: now - 5 * day)
        d.end = now - day
        XCTAssertTrue(DetoxLog.running(entries: [d], foods: [:], now: now).isEmpty)
    }

    /// A counter saved before Sober (goal in `amount`, "days" in `unit`) keeps its days, slips and best, with no cost.
    func testACounterFromBeforeSoberKeepsCounting() {
        let legacy = row("detox-old", DetoxLog.item, now - 40 * day, amount: 30, note: "alcohol")
        var stored = legacy
        stored.unit = "days"
        let entries = [stored, row("s", DetoxLog.slipItem, now - 10 * day, note: "alcohol")]
        let s = DetoxLog.running(entries: entries, foods: [:], now: now).first
        XCTAssertEqual(s?.target, .kind(.alcohol))
        XCTAssertEqual(s?.days(now: now), 10)
        XCTAssertEqual(s?.longest, 30 * day)
        XCTAssertEqual(s?.slips, 1)
        XCTAssertEqual(s?.setup, DetoxLog.Setup())
    }

    func testTheCostRidesTheCounterRow() {
        let setup = DetoxLog.Setup(moneyPerDay: 12.5, currency: "EUR", minutesPerDay: 45)
        var r = detox(.kind(.smoking), from: now - 3 * day)
        (r.amount, r.unit) = setup.stored
        XCTAssertEqual(DetoxLog.Setup(row: r), setup)
        var none = r
        (none.amount, none.unit) = DetoxLog.Setup().stored
        XCTAssertEqual(DetoxLog.Setup(row: none), DetoxLog.Setup())
    }

    func testAKeptSlipIsNotedAndTheCountGoesOn() {
        var kept = row("k", DetoxLog.slipItem, now - 2 * day, note: "smoking")
        kept.unit = DetoxLog.keptUnit
        let entries = [detox(.kind(.smoking), from: now - 9 * day), kept, row("t", "tobacco", now - 20 * day)]
        let s = DetoxLog.running(entries: entries, foods: [:], now: now).first
        XCTAssertEqual(s?.days(now: now), 9)
        XCTAssertEqual(s?.slips, 0)
        XCTAssertEqual(s?.noted, 1)
    }

    func testStretchesCountStoppedCountersToo() {
        var stopped = detox(.sugar, from: now - 50 * day)
        stopped.end = now - 20 * day
        let entries = [stopped, row("a", "addedSugar", now - 40 * day), detox(.alcohol, from: now - 5 * day)]
        let days = DetoxLog.stretches(entries: entries, foods: [:], now: now).map(\.days).sorted()
        XCTAssertEqual(days, [5, 10, 20])
    }

    func testALogItemDetoxCountsItsEntries() {
        let target = DetoxLog.Target.named("nicotine")
        XCTAssertEqual(target, .item("tobacco"))
        let entries = [detox(.item("tobacco"), from: now - 10 * day), row("t", "tobacco", now - 4 * day)]
        XCTAssertEqual(DetoxLog.running(entries: entries, foods: [:], now: now).first?.days(now: now), 4)
    }

    func testYourOwnDetoxSlipsOnlyWithISlipped() {
        let target = DetoxLog.Target.named("Social media")
        XCTAssertEqual(target, .own("Social media"))
        let slip = row("s", DetoxLog.slipItem, now - 2 * day, note: "own:Social media")
        let other = row("o", DetoxLog.slipItem, now - 1 * day, note: "alcohol")
        let entries = [detox(.own("Social media"), from: now - 10 * day), slip, other]
        let s = DetoxLog.running(entries: entries, foods: [:], now: now).first
        XCTAssertEqual(s?.days(now: now), 2)
        XCTAssertEqual(s?.target.title, "Social media")
    }

    func testTargetKeysRoundTrip() {
        for t in [DetoxLog.Target.kind(.sugar), .item("tobacco"), .own("Late screens")] {
            XCTAssertEqual(DetoxLog.Target(key: t.key), t)
        }
    }

    func testComparisonWaitsForAWeekOnBothSides() {
        let start = Date(timeIntervalSince1970: TimeInterval(now - 3 * day))
        let days = (0..<20).map { i in
            night(Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(now - i * day))), hrv: 50, rhr: 55, sleep: 420, recovery: 60)
        }
        let c = DetoxLog.compare(days: days, start: start, now: Date(timeIntervalSince1970: TimeInterval(now)))
        XCTAssertFalse(c.ready)
        XCTAssertTrue(c.visible.isEmpty)
    }

    func testComparisonShowsBetterAndWorseBeyondTheWobble() {
        let nowDate = Date(timeIntervalSince1970: TimeInterval(now))
        let start = nowDate.addingTimeInterval(-10 * 86_400)
        var days: [DailyMetric] = []
        for i in 0..<40 {
            let key = Repository.localDayKey(nowDate.addingTimeInterval(-Double(i) * 86_400))
            let during = key > Repository.localDayKey(start)
            days.append(night(key, hrv: during ? 58 : 50, rhr: during ? 52 : 55, sleep: during ? 410 : 420,
                              recovery: during ? 62 : 60))
        }
        let c = DetoxLog.compare(days: days, start: start, now: nowDate)
        XCTAssertTrue(c.ready)
        let byMetric = Dictionary(uniqueKeysWithValues: c.changes.map { ($0.metric, $0) })
        XCTAssertEqual(byMetric[.hrv]?.better, true, "HRV up 16 %")
        XCTAssertEqual(byMetric[.restingHR]?.better, true, "resting HR down 3 bpm is better")
        XCTAssertNil(byMetric[.sleep]?.better, "10 min is inside the wobble")
        XCTAssertNil(byMetric[.recovery]?.better, "2 points is inside the wobble")
        XCTAssertEqual(c.visible.map(\.metric), [.hrv, .restingHR])
    }
}
