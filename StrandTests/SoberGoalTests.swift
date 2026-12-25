import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// Cutting down: a week with a limit. It never becomes a counter, so it has no chip and no Clear Run.
final class SoberGoalTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    /// A Thursday at noon, by the phone's own clock.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))! }

    private func at(_ back: Int, hour: Int = 20) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 17 - back, hour: hour))!
    }

    private func goal(_ target: DetoxLog.Target, _ setup: SoberGoal.Setup, back: Int = 3, hour: Int = 0) -> LogEntryRow {
        SoberGoal.goalRow(target, setup: setup, start: at(back, hour: hour), day: Repository.localDayKey(at(back, hour: hour)))
    }

    private func entry(_ id: String, _ item: String, back: Int, amount: Double? = nil, unit: String? = nil, timed: Bool = true) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: Repository.localDayKey(at(back)),
                    start: timed ? Int(at(back).timeIntervalSince1970) : nil, amount: amount, unit: unit, answer: true, source: "sheet", createdAt: 0)
    }

    private func running(_ rows: [LogEntryRow]) -> SoberGoal.State? {
        SoberGoal.running(entries: rows, foods: [:], now: Int(now.timeIntervalSince1970), calendar: calendar).first
    }

    func testTheSetupRidesTheRow() {
        let full = SoberGoal.Setup(limit: 6, unit: .drinks, freeDays: 2, usual: 14, price: 5.5, currency: "EUR")
        XCTAssertEqual(SoberGoal.Setup(row: goal(.kind(.alcohol), full)), full)
        let bare = SoberGoal.Setup(limit: 0, unit: .times)
        XCTAssertEqual(SoberGoal.Setup(row: goal(.own("Phone"), bare)), bare)
        XCTAssertNil(SoberGoal.Setup(row: SoberGoal.hadRow(.own("Phone"), amount: 1, at: now, day: "2026-12-17")))
    }

    func testTheWeekCountsWhatTheLogHolds() throws {
        let rows = [goal(.kind(.alcohol), .init(limit: 6, unit: .drinks, freeDays: 2)),
                    entry("a", "alcohol", back: 3), entry("b", "alcohol", back: 1, amount: 2),
                    entry("day", "alcohol", back: 0, timed: false), entry("old", "alcohol", back: 6), entry("c", "coffee", back: 1)]
        let state = try XCTUnwrap(running(rows))
        XCTAssertEqual(state.week.count, 7)
        XCTAssertEqual(state.week.first, Repository.localDayKey(at(3)), "Monday")
        XCTAssertEqual(state.usedThisWeek, 4, "one with only a day counts, the week before does not")
        XCTAssertEqual(state.freeDays(today: Repository.localDayKey(now)), 1, "Tuesday")
    }

    func testACoffeeIsOneCupHoweverStrong() {
        XCTAssertEqual(running([goal(.kind(.caffeine), .init(limit: 7, unit: .cups)), entry("c", "coffee", back: 1, amount: 95, unit: "mg")])?.usedThisWeek, 1)
    }

    func testAVapeIsNoCigarette() {
        let rows = [goal(.kind(.smoking), .init(limit: 20, unit: .cigarettes)), entry("t", "tobacco", back: 1), entry("v", "vape", back: 1)]
        XCTAssertEqual(running(rows)?.usedThisWeek, 1)
    }

    func testAHabitTheLogDoesNotKnowKeepsItsOwnRows() throws {
        let target = DetoxLog.Target.own("Phone")
        let had = SoberGoal.hadRow(target, amount: 2, at: at(1), day: Repository.localDayKey(at(1)))
        let planned = SoberGoal.planRow(target, amount: 1, at: now, day: Repository.localDayKey(now))
        let other = SoberGoal.hadRow(.own("Gambling"), amount: 50, at: at(1), day: Repository.localDayKey(at(1)))
        let state = try XCTUnwrap(running([goal(target, .init(limit: 7, unit: .hours)), had, planned, other]))
        XCTAssertEqual(state.usedThisWeek, 2)
        XCTAssertEqual(state.planned[Repository.localDayKey(now)], 1)
        XCTAssertNil(SoberGoal.logItem(target, unit: .hours))
        XCTAssertEqual(SoberGoal.logItem(.kind(.alcohol), unit: .drinks), "alcohol")
        XCTAssertNil(SoberGoal.logItem(.kind(.caffeine), unit: .cups), "a cup's strength is asked elsewhere")
        XCTAssertEqual(planned.id, SoberGoal.planRow(target, amount: 3, at: now, day: Repository.localDayKey(now)).id, "one plan a day")
    }

    func testAPlanMayCarryItsHour() throws {
        let target = DetoxLog.Target.kind(.alcohol), today = Repository.localDayKey(now)
        let timed = SoberGoal.planRow(target, amount: 2, hour: 19, at: now, day: today)
        let state = try XCTUnwrap(running([goal(target, .init(limit: 6, unit: .drinks)), timed]))
        XCTAssertEqual(state.planned[today], 2)
        XCTAssertEqual(state.plannedHour[today], 19)
        XCTAssertEqual(state.usedThisWeek, 0, "planned is not had")
        let plain = SoberGoal.planRow(target, amount: 2, at: now, day: today)
        XCTAssertEqual(plain.id, timed.id, "one plan a day")
        XCTAssertNil(running([goal(target, .init(limit: 6, unit: .drinks)), plain])?.plannedHour[today])
    }

    func testTheDaysChoicesFitTheGoal() {
        func choices(_ limit: Double, _ unit: SoberGoal.Unit, freeDays: Int = 0) -> [Double] {
            SoberGoal.Setup(limit: limit, unit: unit, freeDays: freeDays).dayChoices
        }
        XCTAssertEqual(choices(6, .drinks, freeDays: 2), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(choices(40, .cigarettes), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
        XCTAssertEqual(choices(140, .cigarettes), [0, 5, 10, 15, 20, 25, 30])
        XCTAssertEqual(choices(50, .money), [0, 10, 20, 30, 40, 50])
        XCTAssertEqual(choices(500, .money), [0, 20, 40, 60, 80, 100, 120])
        for limit in stride(from: 1.0, through: 1_000, by: 7) {
            for free in 0...6 {
                let all = choices(limit, .times, freeDays: free)
                XCTAssertLessThanOrEqual(all.count, 10)
                XCTAssertGreaterThan(all.last ?? 0, limit / Double(7 - free), "room above a day's share")
            }
        }
    }

    func testMoneyIsKeptOnlyForWholeWeeks() {
        let setup = SoberGoal.Setup(limit: 6, unit: .drinks, usual: 10, price: 5, currency: "EUR")
        XCTAssertNil(running([goal(.kind(.alcohol), setup, back: 2)])?.kept)
        // Began on Monday the 7th at midnight: that week is whole, with four drinks in it.
        let rows = [goal(.kind(.alcohol), setup, back: 10), entry("a", "alcohol", back: 8, amount: 4), entry("b", "alcohol", back: 1, amount: 9)]
        XCTAssertEqual(running(rows)?.kept, 30)
        // Began in the middle of that week: it is not whole.
        XCTAssertNil(running([goal(.kind(.alcohol), setup, back: 8)])?.kept)
        XCTAssertNil(running([goal(.kind(.alcohol), .init(limit: 6, unit: .drinks), back: 10)])?.kept)
    }

    /// The promise of the brief: no chip and no Clear Run for a goal, however long it runs.
    func testAGoalIsNeverACounter() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLogEntries([goal(.kind(.alcohol), .init(limit: 6, unit: .drinks), back: 400), entry("a", "alcohol", back: 1)])
        let seconds = Int(now.timeIntervalSince1970)
        for runningOnly in [true, false] {
            let read = await SoberStore.log(in: store, runningOnly: runningOnly)
            XCTAssertTrue(DetoxLog.running(entries: read.entries, foods: read.foods, now: seconds).isEmpty)
            XCTAssertTrue(DetoxLog.upcoming(entries: read.entries, now: seconds).isEmpty)
            XCTAssertTrue(DetoxLog.stretches(entries: read.entries, foods: read.foods, now: seconds).isEmpty, "nothing for Clear Run")
        }
        let goals = await SoberStore.goalLog(in: store)
        XCTAssertEqual(SoberGoal.running(entries: goals.entries, foods: goals.foods, now: seconds).count, 1)
        XCTAssertTrue(DetoxLog.quietItems.contains(SoberGoal.item))
        XCTAssertTrue(DetoxLog.quietItems.contains(SoberDay.item))
    }

    @MainActor
    func testThePageGetsAGoalApartFromTheCounters() async throws {
        let repo = Repository(deviceId: "my-whoop")
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let start = Date().addingTimeInterval(-40 * 86_400)
        await repo.saveSoberRow(SoberGoal.goalRow(.own("Phone"), setup: .init(limit: 7, unit: .hours), start: start, day: Repository.localDayKey(start)))
        let shown = await repo.soberShown()
        XCTAssertTrue(shown.counters.isEmpty, "the chips read these")
        let goal = try XCTUnwrap(shown.goals.first)
        let wrote = await repo.logSoberUse(goal, amount: 2, day: Repository.localDayKey(Date()))
        XCTAssertEqual(wrote.count, 1)
        let after = await repo.soberShown()
        XCTAssertEqual(after.goals.first?.usedThisWeek, 2)
        await repo.deleteSoberGoal(goal)
        let left = try await store.logEntries(deviceId: LogBook.deviceId, items: [SoberGoal.item], from: "0000-01-01", to: "9999-12-31")
        XCTAssertTrue(left.isEmpty)
    }

    func testDrugsHaveNoCutDownGoal() {
        XCTAssertFalse(SoberPack.drugs.canCutDown)
        for pack in SoberPack.allCases { XCTAssertEqual(SoberGoal.Unit.choices(for: pack).first, SoberGoal.Unit.usual(for: pack)) }
    }
}
