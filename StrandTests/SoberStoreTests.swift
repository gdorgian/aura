import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// Sober's store reads only its own rows, and what it reads gives every counter the count it always had.
@MainActor
final class SoberStoreTests: XCTestCase {
    private let now = 1_800_000_000
    private let day = 86_400

    private func row(_ id: String, _ item: String, _ start: Int?, amount: Double? = nil, unit: String? = nil, note: String? = nil,
                     end: Int? = nil, answer: Bool? = true) -> LogEntryRow {
        let key = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(start ?? now)))
        return LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: key, start: start, end: end, amount: amount, unit: unit,
                           answer: answer, source: "sheet", note: note, createdAt: start ?? now)
    }

    private func counter(_ target: DetoxLog.Target, from start: Int, unit: String? = "days", end: Int? = nil) -> LogEntryRow {
        row("detox-\(target.key)-\(start)", DetoxLog.item, start, amount: 30, unit: unit, note: target.key, end: end)
    }

    private func food(_ id: String, _ nutrient: Nutrient, _ value: Double) -> FoodLogRow {
        var n = Nutrients()
        n[nutrient] = value
        return FoodLogRow(id: id, deviceId: LogBook.deviceId, name: "x", source: "manual", nutrients: n, createdAt: 0)
    }

    /// One wearer's log: counters from before Sober and after it, slips of every kind, and everything else a log holds.
    private func log() -> (rows: [LogEntryRow], foods: [FoodLogRow]) {
        let rows = [
            counter(.kind(.alcohol), from: now - 40 * day), row("beer", "alcohol", now - 9 * day),
            counter(.kind(.caffeine), from: now - 30 * day), row("caffeine-1", "coffee", now - 12 * day, amount: 95),
            row("decaf", "coffee", now - 2 * day, amount: 3), row("tea", "tea", now - 8 * day),
            counter(.kind(.sugar), from: now - 28 * day, unit: "sober|EUR|"), row("m-food-1", FoodLog.item, now - 5 * day, amount: 300),
            counter(.kind(.smoking), from: now - 25 * day), row("smoke", "tobacco", now - 24 * day),
            counter(.item("q:Late snacks"), from: now - 20 * day), row("snack", "q:Late snacks", now - 3 * day),
            counter(.own("Social media"), from: now - 15 * day),
            row("detox-slip", DetoxLog.slipItem, now - 4 * day, note: "own:Social media"),
            row("detox-kept", DetoxLog.slipItem, now - 6 * day, unit: DetoxLog.keptUnit, note: "alcohol"),
            counter(.item("cannabis"), from: now - 90 * day, end: now - 50 * day),
            row("joint", "cannabis", now - 70 * day), row("water-1", "water", now - day, amount: 250), row("mood", "mood", nil, amount: 4),
        ]
        return (rows, [food("m-food-1", .addedSugar, 22)])
    }

    private func store() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        let log = log()
        try await store.upsertLogEntries(log.rows)
        try await store.upsertFoodLogs(log.foods)
        return store
    }

    func testTheNarrowReadGivesEveryCounterItsOldCount() async throws {
        let store = try await store()
        let all = log()
        let foods = Dictionary(uniqueKeysWithValues: all.foods.map { ($0.id, $0) })
        let read = await SoberStore.log(in: store, runningOnly: true)
        let old = DetoxLog.running(entries: all.rows, foods: foods, now: now)
        XCTAssertEqual(old.count, 6)
        XCTAssertEqual(DetoxLog.running(entries: read.entries, foods: read.foods, now: now), old)
        XCTAssertFalse(read.entries.contains { ["water-1", "mood", "joint"].contains($0.id) }, "only what a counter needs")
    }

    func testTheTrophiesStillSeeStoppedCounters() async throws {
        let store = try await store()
        let all = log()
        let foods = Dictionary(uniqueKeysWithValues: all.foods.map { ($0.id, $0) })
        let read = await SoberStore.log(in: store, runningOnly: false)
        XCTAssertEqual(Set(DetoxLog.stretches(entries: read.entries, foods: read.foods, now: now).map(\.seconds)),
                       Set(DetoxLog.stretches(entries: all.rows, foods: foods, now: now).map(\.seconds)))
    }

    func testRowsAuraDoesNotKnowBreakNothing() async throws {
        let store = try await store()
        try await store.upsertLogEntries([
            row("detox-x", DetoxLog.item, now - 3 * day, note: "somethingNew"),
            row("goal", "soberGoal", now - 3 * day, note: "alcohol"), row("am", "soberDay", now - day, unit: "am"),
            row("soberPlan-detox-x", DetoxLog.planItem, nil, note: "not json"),
        ])
        let read = await SoberStore.log(in: store, runningOnly: true)
        XCTAssertEqual(DetoxLog.running(entries: read.entries, foods: read.foods, now: now).count, 6)
        XCTAssertNil(SoberPlan(row: row("soberPlan-detox-x", DetoxLog.planItem, nil, note: "not json")))
    }

    func testACounterStillToBeginIsShownButNeverCounted() {
        let ahead = counter(.kind(.sugar), from: now + 2 * day)
        XCTAssertTrue(DetoxLog.running(entries: [ahead], foods: [:], now: now).isEmpty)
        XCTAssertTrue(DetoxLog.stretches(entries: [ahead], foods: [:], now: now).isEmpty)
        let state = DetoxLog.upcoming(entries: [ahead], now: now).first
        XCTAssertEqual(state?.waits(now: now), 2 * day)
        XCTAssertEqual(state?.seconds(now: now), 0)
        XCTAssertNil(state?.waits(now: now + 3 * day))
        XCTAssertEqual(DetoxLog.running(entries: [ahead], foods: [:], now: now + 5 * day).first?.days(now: now + 5 * day), 3)
    }

    func testAPlanSurvivesItsRow() throws {
        let c = counter(.kind(.alcohol), from: now - day)
        let plan = SoberPlan(reason: "My daughter", plan: "I walk to the harbour", person: .init(name: "Ana", phone: "+30 210"))
        let saved = try XCTUnwrap(plan.row(counter: c, now: now))
        XCTAssertEqual(saved.id, "soberPlan-" + c.id)
        XCTAssertNil(saved.start, "a note is never a moment on the day")
        XCTAssertEqual(SoberPlan(row: saved), plan)
        // Notes from a later Aura with more in them still read.
        let later = row("soberPlan-1", DetoxLog.planItem, nil, note: #"{"version":2,"pack":"alcohol","reason":"Me"}"#)
        XCTAssertEqual(SoberPlan(row: later)?.reason, "Me")
    }

    func testAnOpenUrgePutsItsCounterInFront() {
        let entries = [counter(.kind(.alcohol), from: now - 40 * day), counter(.kind(.sugar), from: now - 3 * day)]
        let running = DetoxLog.running(entries: entries, foods: [:], now: now)
        let at = Date(timeIntervalSince1970: TimeInterval(now - 600))
        var urge = SoberUrge.row(.kind(.alcohol), at: at, day: "2027-01-15")
        XCTAssertEqual(urge.start, now - 600, "saved with the time of the tap")
        XCTAssertNil(urge.answer)
        XCTAssertEqual(SoberUrge.open([urge], now: now), "alcohol")
        XCTAssertEqual(SoberStore.ordered(running: running, upcoming: [], openUrge: "alcohol").map(\.target), [.kind(.alcohol), .kind(.sugar)])
        XCTAssertEqual(SoberStore.ordered(running: running, upcoming: [], openUrge: nil).map(\.target), [.kind(.sugar), .kind(.alcohol)])
        urge.end = now
        XCTAssertNil(SoberUrge.open([urge], now: now))
        XCTAssertNil(SoberUrge.open([SoberUrge.row(.kind(.alcohol), at: at, day: "2027-01-15")], now: now + 2 * day))
    }

    func testAnUrgeNeverResetsACount() {
        var urge = SoberUrge.row(.kind(.alcohol), at: Date(timeIntervalSince1970: TimeInterval(now - day)), day: "2027-01-14")
        urge.answer = false
        let s = DetoxLog.running(entries: [counter(.kind(.alcohol), from: now - 10 * day), urge], foods: [:], now: now).first
        XCTAssertEqual(s?.days(now: now), 10)
    }

    /// No chip in the 24 hours after a slip, whether the count started again or the slip was only noted.
    func testASlipOfEitherKindHoldsTheChipForADay() throws {
        let c = counter(.kind(.alcohol), from: now - 30 * day)
        for unit in [nil, DetoxLog.keptUnit] {
            let slip = row("detox-s", DetoxLog.slipItem, now - 3_600, unit: unit, note: "alcohol")
            let state = try XCTUnwrap(DetoxLog.running(entries: [c, slip], foods: [:], now: now).first)
            XCTAssertTrue(state.slippedToday(now: now))
            XCTAssertFalse(state.slippedToday(now: now + day))
            XCTAssertEqual(state.days(now: now), unit == nil ? 0 : 30)
        }
        let free = try XCTUnwrap(DetoxLog.running(entries: [c], foods: [:], now: now).first)
        XCTAssertFalse(free.slippedToday(now: now))
    }

    /// Starting again keeps every chip, whether the count was reset by a slip or the counter was stopped and made anew.
    func testChipsStayEarnedAcrossStarts() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLogEntries([
            counter(.kind(.smoking), from: now - 100 * day, end: now - 60 * day),
            counter(.kind(.smoking), from: now - 20 * day), row("smoke", "tobacco", now - 10 * day),
        ])
        let read = await SoberStore.log(in: store, runningOnly: true)
        let state = try XCTUnwrap(DetoxLog.running(entries: read.entries, foods: read.foods, now: now).first)
        let chips = state.chips(now: now)
        XCTAssertEqual(chips.map(\.chip.days), [1, 3, 7, 14, 30])
        XCTAssertEqual(chips[2].times.map(\.since), [now - 100 * day, now - 20 * day, now - 10 * day])
        XCTAssertEqual(state.slips, 1)
        XCTAssertEqual(state.longest, 10 * day, "the count is this counter's alone")
    }

    func testAPlanFromBeforeChipsKeepsItsReasonOffThem() {
        let old = row("soberPlan-x", DetoxLog.planItem, nil, note: #"{"version":1,"reason":"My daughter"}"#)
        XCTAssertEqual(SoberPlan(row: old)?.reason, "My daughter")
        XCTAssertNil(SoberPlan(row: old)?.reasonOnChips)
    }

    func testDeletingACounterTakesItsOwnRowsOnly() {
        let old = counter(.kind(.alcohol), from: now - 100 * day, end: now - 50 * day)
        let live = counter(.kind(.alcohol), from: now - 20 * day)
        let rows = [row("s-old", DetoxLog.slipItem, now - 80 * day, note: "alcohol"), row("s", DetoxLog.slipItem, now - 5 * day, note: "alcohol"),
                    row("u", DetoxLog.urgeItem, now - 4 * day, note: "alcohol"), row("u-sugar", DetoxLog.urgeItem, now - 4 * day, note: "sugar"),
                    row("beer", "alcohol", now - 6 * day)]
        XCTAssertEqual(Set(DetoxLog.belongings(of: live, in: rows)), [live.id, "soberPlan-" + live.id, "s", "u"])
        XCTAssertEqual(Set(DetoxLog.belongings(of: old, in: rows)), [old.id, "soberPlan-" + old.id, "s-old"])
    }

    /// Svea without the sensitive grant, the insights and the plain log all filter on these.
    func testEveryItemSoberWritesIsHidden() {
        XCTAssertTrue(DetoxLog.items.isSuperset(of: [DetoxLog.item, DetoxLog.slipItem, DetoxLog.planItem, DetoxLog.urgeItem, "soberGoal", "soberDay"]))
        XCTAssertFalse(DetoxLog.quietItems.contains(DetoxLog.slipItem), "slips stay on the Timeline")
    }

    func testDeleteEverythingTakesSobersRows() async throws {
        let store = try await store()
        let c = counter(.kind(.alcohol), from: now - 40 * day)
        try await store.upsertLogEntries([SoberUrge.row(.kind(.alcohol), at: Date(), day: "2027-01-15"),
                                          try XCTUnwrap(SoberPlan(reason: "Me").row(counter: c, now: now))])
        try await store.deleteAllData(deviceId: LogBook.deviceId)
        let left = try await store.logEntries(deviceId: LogBook.deviceId, items: DetoxLog.items, from: "0000-01-01", to: "9999-12-31")
        XCTAssertTrue(left.isEmpty)
    }

    func testNotesAndUrgesStayOutOfTheLogEveryoneElseReads() async throws {
        let repo = Repository(deviceId: "my-whoop")
        let store = try await store()
        repo.setStoreForTesting(store)
        let c = counter(.kind(.alcohol), from: now - 40 * day)
        let urge = SoberUrge.row(.kind(.alcohol), at: Date(timeIntervalSince1970: TimeInterval(now)), day: "2027-01-15")
        await repo.saveSoberUrge(urge)
        await repo.saveSoberPlan(SoberPlan(reason: "Me"), counter: c)
        let kept = try await store.logEntries(deviceId: LogBook.deviceId, items: DetoxLog.quietItems, from: "0000-01-01", to: "9999-12-31")
        XCTAssertEqual(Set(kept.map(\.id)), [urge.id, SoberPlan.id(counter: c.id)])
        let seen = await repo.logEntries(from: "0000-01-01", to: "9999-12-31")
        XCTAssertFalse(seen.contains { DetoxLog.quietItems.contains($0.item) })
        XCTAssertTrue(seen.contains { $0.item == DetoxLog.item }, "the counter's own row stays on the Timeline")
        await repo.saveSoberPlan(SoberPlan(), counter: c)
        let left = try await store.logEntries(deviceId: LogBook.deviceId, ids: [SoberPlan.id(counter: c.id)])
        XCTAssertTrue(left.isEmpty, "an emptied note is removed")
    }

    func testUndoingADeletedSlipKeepsItsRow() async throws {
        let repo = Repository(deviceId: "my-whoop")
        let store = try await store()
        repo.setStoreForTesting(store)
        let rows = try await store.logEntries(deviceId: LogBook.deviceId, ids: ["detox-slip"])
        let slip = try XCTUnwrap(rows.first)
        try await store.deleteLogEntries(ids: [slip.id])
        await repo.restoreLogEntry(Repository.DeletedLogEntry(row: slip))
        let back = try await store.logEntries(deviceId: LogBook.deviceId, ids: [slip.id])
        XCTAssertEqual(back, [slip])
    }
}
