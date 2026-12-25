import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// Ending a counter keeps everything, and bringing it back never invents a day: the pure rules, then the stored rows.
@MainActor
final class SoberEndingTests: XCTestCase {
    private let now = Int(Date().timeIntervalSince1970)
    private let day = 86_400

    private func row(_ id: String, _ item: String, _ start: Int, end: Int? = nil, unit: String? = nil, note: String? = nil, created: Int? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(start))),
                    start: start, end: end, unit: unit, answer: true, source: "sheet", note: note, createdAt: created ?? start)
    }

    private func counter(_ id: String, days: Int, endedDaysAgo: Int? = nil, note: String = "alcohol") -> LogEntryRow {
        row(id, DetoxLog.item, now - days * day, end: endedDaysAgo.map { now - $0 * day }, unit: "sober||", note: note)
    }

    private func repository(_ rows: [LogEntryRow]) async throws -> (Repository, WhoopStore) {
        let repo = Repository(deviceId: "my-whoop")
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        try await store.upsertLogEntries(rows)
        return (repo, store)
    }

    // MARK: Ended

    /// Rows stopped with the old button, one of them from before Sober had costs.
    func testOldEndedCountersAreThereAndGrowNoMore() async throws {
        var old = counter("detox-old", days: 60, endedDaysAgo: 40, note: "smoking")
        old.unit = "days"
        old.amount = 30
        let (repo, _) = try await repository([old, counter("detox-a", days: 30, endedDaysAgo: 10), row("s", DetoxLog.slipItem, now - 25 * day, note: "alcohol")])
        let shown = await repo.soberShown()
        XCTAssertTrue(shown.counters.isEmpty)
        XCTAssertEqual(shown.ended.map(\.id), ["detox-a", "detox-old"], "the last ended first")
        for later in [0, 100] {
            let ended = await repo.endedDetoxes(now: Date().addingTimeInterval(Double(later * day)))
            XCTAssertEqual(ended.map { $0.days(now: $0.last(now: now + later * day)) }, [15, 20])
        }
    }

    func testEndingKeepsTheRowsAndTheNotes() async throws {
        let c = counter("detox-a", days: 23)
        let (repo, store) = try await repository([c])
        await repo.saveSoberPlan(SoberPlan(reason: "Me"), counter: c)
        await repo.stopDetox(c)
        let shown = await repo.soberShown()
        XCTAssertTrue(shown.counters.isEmpty)
        XCTAssertEqual(shown.ended.map(\.id), ["detox-a"])
        XCTAssertEqual(shown.plans["detox-a"]?.reason, "Me")
        let chips = await repo.endedDetoxes().first?.chips(now: now).map(\.chip.days)
        XCTAssertEqual(chips, [1, 3, 7, 14])
        let rows = try await store.logEntries(deviceId: LogBook.deviceId, ids: ["detox-a"])
        XCTAssertNotNil(rows.first?.end)
    }

    func testACounterStillAheadCanBeEndedToo() async throws {
        let c = row("detox-a", DetoxLog.item, now + 3 * day, unit: "sober||", note: "alcohol", created: now - 2 * day)
        let (repo, _) = try await repository([c])
        await repo.stopDetox(c)
        let shown = await repo.soberShown()
        XCTAssertTrue(shown.counters.isEmpty)
        XCTAssertEqual(shown.ended.count, 1)
    }

    // MARK: Brought back

    func testYesCountsEveryDay() async throws {
        let (repo, _) = try await repository([counter("detox-a", days: 40, endedDaysAgo: 15)])
        let back = await repo.bringBackDetox("detox-a")
        XCTAssertTrue(back)
        let shown = await repo.soberShown()
        XCTAssertEqual(shown.counters.first?.days(now: now), 40)
        XCTAssertEqual(shown.counters.first?.started, now - 40 * day)
        XCTAssertTrue(shown.ended.isEmpty)
    }

    func testNoKeepsTheOldDaysAndCountsNoneBetween() async throws {
        let old = counter("detox-a", days: 60, endedDaysAgo: 40)
        let (repo, store) = try await repository([old])
        let found = await repo.endedDetoxes()
        let ended = try XCTUnwrap(found.first)
        await repo.bringBackDetox("detox-a")
        await repo.saveSoberSlip(ended, kept: false, at: Date(timeIntervalSince1970: TimeInterval(now - 5 * day)), trigger: nil, ended: old)
        let shown = await repo.soberShown()
        let state = try XCTUnwrap(shown.counters.first)
        XCTAssertEqual(state.days(now: now), 5)
        XCTAssertEqual(state.closed, [.init(from: now - 60 * day, to: now - 40 * day)], "twenty days, not fifty-five")
        XCTAssertEqual(state.chips(now: now).map(\.chip.days), [1, 3, 7, 14], "no 30-day chip for days nobody counted")
        XCTAssertEqual(state.longest, 20 * day)
        let log = await repo.soberLog()
        XCTAssertEqual(DetoxLog.stretches(entries: log.entries, foods: log.foods, now: now).map(\.days).sorted(), [5, 20], "Clear Run agrees")
        // Undo puts it back among the ended.
        try XCTUnwrap(NoopToastCenter.shared.current?.actions.first).run()
        for _ in 0..<100 {
            let slips = try await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.slipItem], from: "0000-01-01", to: "9999-12-31")
            let now = await repo.soberShown()
            if slips.isEmpty, now.counters.isEmpty, now.ended.count == 1 { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("undo ends it again")
    }

    func testOnlyOneCounterRunsForAHabit() async throws {
        let (repo, _) = try await repository([counter("detox-a", days: 40, endedDaysAgo: 15), counter("detox-b", days: 3)])
        let back = await repo.bringBackDetox("detox-a")
        XCTAssertFalse(back)
        let shown = await repo.soberShown()
        XCTAssertEqual(shown.counters.map(\.id), ["detox-b"])
        XCTAssertEqual(shown.ended.map(\.id), ["detox-a"], "still there, to look at or to delete")
    }

    /// Two ended counters for one habit: both can be seen and deleted, each with the chips it had, and the later comes back.
    func testAnOlderEndedCounterIsThereButOnlyTheLaterComesBack() async throws {
        let (repo, _) = try await repository([counter("detox-old", days: 100, endedDaysAgo: 60), counter("detox-new", days: 30, endedDaysAgo: 25)])
        let ended = await repo.endedDetoxes()
        XCTAssertEqual(ended.map(\.id), ["detox-new", "detox-old"])
        XCTAssertEqual(ended.map(\.closed.count), [1, 0], "the later has the older one's stretch, not the other way round")
        let older = await repo.bringBackDetox("detox-old")
        XCTAssertFalse(older)
        let later = await repo.bringBackDetox("detox-new")
        XCTAssertTrue(later)
        let shown = await repo.soberShown()
        XCTAssertEqual(shown.counters.map(\.id), ["detox-new"])
        XCTAssertEqual(shown.ended.map(\.id), ["detox-old"])
    }

    /// Ended after 25 days and brought back on day 40: the 30-day chip lies in the case and no moment plays, for it or for
    /// the ones given before.
    func testBringingBackGivesNoMoment() async throws {
        let name = "sober-ending-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(now - 100 * day, forKey: "noop.sober.chips.from")
        let marks = NoopChipMarks(defaults: defaults)
        let (repo, _) = try await repository([counter("detox-a", days: 40, endedDaysAgo: 15)])
        await repo.bringBackDetox("detox-a")
        let shown = await repo.soberShown()
        let noon = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970) + 43_200
        XCTAssertEqual(shown.counters.count, 1)
        XCTAssertTrue(marks.due(shown, now: noon, peeking: true).isEmpty)
        XCTAssertTrue(shown.counters[0].chips(now: now).contains { $0.chip.days == 30 })
    }

    // MARK: A break

    func testABreakCountsOnAndLeavesToday() async throws {
        let c = counter("detox-a", days: 23)
        let (repo, _) = try await repository([c])
        await repo.saveSoberPlan(SoberPlan(reason: "Me"), counter: c)
        await repo.restDetox("detox-a", true)
        let away = await repo.soberShown()
        XCTAssertTrue(away.counters.isEmpty, "Today, the moments, the notices and the widgets read these")
        XCTAssertEqual(away.resting.first?.days(now: now), 23)
        XCTAssertTrue(away.ended.isEmpty)
        let running = await repo.runningDetoxes()
        XCTAssertEqual(running.count, 1, "Clear Run and Svea still count it")
        await repo.restDetox("detox-a", false)
        let back = await repo.soberShown()
        XCTAssertEqual(back.counters.first?.days(now: now), 23)
        XCTAssertTrue(back.resting.isEmpty)
        XCTAssertEqual(back.plans["detox-a"]?.reason, "Me")
    }

    // MARK: Deleting

    func testOnlyAnEmptyCounterMadeTodayGoesAtOnce() {
        func state(created: Int, slips: Int = 0) -> DetoxLog.State {
            // Its quit date may be years back: it is when it was made that counts.
            .init(row: row("detox-a", DetoxLog.item, now - 400 * day, note: "alcohol", created: created), target: .kind(.alcohol), setup: .init(),
                  started: now - 400 * day, lastSlip: nil, slips: slips, noted: 0, longest: 0)
        }
        let fresh = state(created: now - 3_600)
        XCTAssertTrue(DetoxLog.isJustMade(fresh, plan: nil, moments: [], now: now))
        var chosen = SoberPlan()
        chosen.vapeAsked = true
        XCTAssertTrue(DetoxLog.isJustMade(fresh, plan: chosen, moments: [], now: now), "a choice at the start is no note")
        XCTAssertFalse(DetoxLog.isJustMade(fresh, plan: SoberPlan(reason: "Me"), moments: [], now: now))
        XCTAssertFalse(DetoxLog.isJustMade(fresh, plan: nil, moments: [.init(at: now, kind: .urge)], now: now))
        XCTAssertFalse(DetoxLog.isJustMade(state(created: now - 3_600, slips: 1), plan: nil, moments: [], now: now))
        XCTAssertFalse(DetoxLog.isJustMade(state(created: now - day), plan: nil, moments: [], now: now))
    }

    func testDeletingAnEndedCounterTakesItsRowsAndNoOthers() async throws {
        let c = counter("detox-a", days: 30, endedDaysAgo: 10)
        let (repo, store) = try await repository([
            c, row("detox-in", DetoxLog.slipItem, now - 20 * day, note: "alcohol"), row("soberUrge-in", DetoxLog.urgeItem, now - 21 * day, note: "alcohol"),
            row("soberUrge-out", DetoxLog.urgeItem, now - 50 * day, note: "alcohol"), row("detox-other", DetoxLog.slipItem, now - 20 * day, note: "sugar"),
            row("beer", "alcohol", now - 22 * day), counter("detox-b", days: 100, endedDaysAgo: 60),
        ])
        await repo.saveSoberPlan(SoberPlan(reason: "Me"), counter: c)
        await repo.deleteDetox(c)
        let left = try await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.item, DetoxLog.slipItem, DetoxLog.urgeItem, DetoxLog.planItem, "alcohol"],
                                              from: "0000-01-01", to: "9999-12-31").map(\.id)
        XCTAssertEqual(Set(left), ["soberUrge-out", "detox-other", "beer", "detox-b"])
        let shown = await repo.soberShown()
        XCTAssertEqual(shown.ended.map(\.id), ["detox-b"], "the older one for the same thing stays")
    }
}
