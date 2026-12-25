import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The fast is read from the log: a started fast, or the time since the last calories.
final class FastLogTests: XCTestCase {
    private let now = 1_800_000_000

    private func row(_ id: String, _ item: String, _ start: Int, end: Int? = nil, amount: Double? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: "2027-01-15", start: start, end: end,
                    amount: amount, answer: true, source: "sheet", createdAt: start)
    }

    private func food(_ id: String, kcal: Double) -> FoodLogRow {
        var n = Nutrients()
        n[.energy] = kcal
        return FoodLogRow(id: id, deviceId: LogBook.deviceId, name: "x", source: "manual", nutrients: n, createdAt: 0)
    }

    func testFastRunsFromTheLastFood() {
        let dinner = row("m-food-1", FoodLog.item, now - 14 * 3600, amount: 600)
        let state = FastLog.current(entries: [dinner], foods: ["m-food-1": food("m-food-1", kcal: 600)], rule: .clean, now: now)
        XCTAssertEqual(state?.start, now - 14 * 3600)
        XCTAssertEqual(state?.started, false)
    }

    func testBlackCoffeeKeepsACleanFastButNotAStrictOne() {
        let dinner = row("m-food-1", FoodLog.item, now - 14 * 3600, amount: 600)
        let coffee = row("m-food-2", FoodLog.item, now - 2 * 3600, amount: 5)
        let foods = ["m-food-1": food("m-food-1", kcal: 600), "m-food-2": food("m-food-2", kcal: 5)]
        XCTAssertEqual(FastLog.current(entries: [dinner, coffee], foods: foods, rule: .clean, now: now)?.start, now - 14 * 3600)
        XCTAssertEqual(FastLog.current(entries: [dinner, coffee], foods: foods, rule: .strict, now: now)?.start, now - 2 * 3600)
    }

    func testAlcoholEndsAFast() {
        let dinner = row("m-food-1", FoodLog.item, now - 14 * 3600, amount: 600)
        let wine = row("a", "alcohol", now - 3 * 3600)
        let state = FastLog.current(entries: [dinner, wine], foods: ["m-food-1": food("m-food-1", kcal: 600)], rule: .clean, now: now)
        XCTAssertEqual(state?.start, now - 3 * 3600)
    }

    func testAStartedFastRunsWithoutFoodLogs() {
        let fast = row("f", FastLog.item, now - 5 * 3600)
        let state = FastLog.current(entries: [fast], foods: [:], rule: .clean, now: now)
        XCTAssertEqual(state?.start, now - 5 * 3600)
        XCTAssertEqual(state?.started, true)
    }

    func testFoodAfterAStartedFastEndsIt() {
        let fast = row("f", FastLog.item, now - 10 * 3600)
        let lunch = row("m-food-1", FoodLog.item, now - 1 * 3600, amount: 500)
        let state = FastLog.current(entries: [fast, lunch], foods: ["m-food-1": food("m-food-1", kcal: 500)], rule: .clean, now: now)
        XCTAssertEqual(state?.started, false)
        XCTAssertEqual(state?.start, now - 1 * 3600)
    }

    func testNoFoodLogsAndNoStartedFastIsNotAFast() {
        XCTAssertNil(FastLog.current(entries: [row("w", "water", now - 3600)], foods: [:], rule: .clean, now: now))
    }

    func testEndingAStartedFastStartsTheNextOneForFoodLoggers() {
        let dinner = row("m-food-1", FoodLog.item, now - 20 * 3600, amount: 600)
        let fast = row("f", FastLog.item, now - 19 * 3600, end: now - 2 * 3600)
        let state = FastLog.current(entries: [dinner, fast], foods: ["m-food-1": food("m-food-1", kcal: 600)], rule: .clean, now: now)
        XCTAssertEqual(state?.start, now - 2 * 3600)
    }

    /// Eaten at 14:00, logged in another app at 17:00, with the fast already ended at 17:00.
    func testAMealLoggedLateEndsTheFastWhenItWasEaten() {
        let fast = row("f", FastLog.item, now - 20 * 3600, end: now - 1 * 3600)
        let lunch = row("m-food-1", FoodLog.item, now - 4 * 3600, amount: 600)
        let foods = ["m-food-1": food("m-food-1", kcal: 600)]
        XCTAssertEqual(FastLog.history(entries: [fast, lunch], foods: foods, rule: .clean, now: now, days: 7).map(\.hours), [16])
        XCTAssertEqual(FastLog.current(entries: [fast, lunch], foods: foods, rule: .clean, now: now)?.start, now - 4 * 3600)
    }

    func testAnEndedFastKeepsItsEndWithoutFoodInsideIt() {
        let fast = row("f", FastLog.item, now - 20 * 3600, end: now - 5 * 3600)
        let lunch = row("m-food-1", FoodLog.item, now - 4 * 3600, amount: 600)
        let coffee = row("m-food-2", FoodLog.item, now - 10 * 3600, amount: 5)
        let foods = ["m-food-1": food("m-food-1", kcal: 600), "m-food-2": food("m-food-2", kcal: 5)]
        XCTAssertEqual(FastLog.end(of: fast, entries: [fast, lunch, coffee], foods: foods, rule: .strict), now - 5 * 3600)
    }

    func testAFastStartedAsFarBackAsAllowedStillRuns() {
        let fast = row("f", FastLog.item, now - FastLog.startBackHours * 3600)
        XCTAssertEqual(FastLog.current(entries: [fast], foods: [:], rule: .clean, now: now)?.start, now - FastLog.startBackHours * 3600)
    }

    func testFastsStopAt72Hours() {
        let fast = row("f", FastLog.item, now - 73 * 3600)
        XCTAssertNil(FastLog.current(entries: [fast], foods: [:], rule: .clean, now: now))
    }

    func testHistoryJoinsMealGapsAndStartedFasts() {
        let entries = [
            row("m-food-1", FoodLog.item, now - 40 * 3600, amount: 600),   // dinner two days ago
            row("m-food-2", FoodLog.item, now - 24 * 3600, amount: 500),   // 16 h later
            row("m-food-3", FoodLog.item, now - 20 * 3600, amount: 400),   // a 4 h gap: not a fast
            row("f", FastLog.item, now - 19 * 3600, end: now - 1 * 3600),  // a started fast of 18 h
        ]
        let foods = Dictionary(uniqueKeysWithValues: ["m-food-1", "m-food-2", "m-food-3"].map { ($0, food($0, kcal: 500)) })
        let h = FastLog.history(entries: entries, foods: foods, rule: .clean, now: now, days: 7)
        XCTAssertEqual(h.map(\.hours), [16, 18])
        XCTAssertEqual(h.last?.started, true)
    }

    func testNightsInsideLongFastsAgainstShorterOnes() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now)))
        var history: [FastLog.Past] = []
        var sleeps: [CachedSleepSession] = []
        var days: [DailyMetric] = []
        for i in 0..<20 {
            let day = cal.date(byAdding: .day, value: -i, to: today)!
            let long = i % 2 == 0
            let end = Int(day.timeIntervalSince1970) + (long ? 12 : 8) * 3600
            history.append(FastLog.Past(start: end - (long ? 16 : 11) * 3600, end: end, started: false))
            let wake = Int(day.timeIntervalSince1970) + 7 * 3600
            sleeps.append(CachedSleepSession(startTs: wake - 8 * 3600, endTs: wake, efficiency: nil, restingHr: nil,
                                             avgHrv: nil, stagesJSON: nil))
            days.append(DailyMetric(day: Repository.localDayKey(day), totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil,
                                    lightMin: nil, disturbances: nil, restingHr: long ? 52 : 55, avgHrv: long ? 60 : 50,
                                    recovery: 60, strain: nil, exerciseCount: nil))
        }
        let c = FastLog.nights(history: history.sorted { $0.start < $1.start }, days: days, goalHours: 16, sleeps: sleeps)
        XCTAssertTrue(c.ready)
        XCTAssertEqual(c.visible.map(\.metric), [.hrv, .restingHR])
    }

    func testSveaReadsThePlanAndTheWeek() {
        var goals = NutritionGoals()
        goals.fasting = .window16
        goals.fastHours = 18
        let week = [FastLog.Past(start: now - 30 * 3600, end: now - 12 * 3600, started: false)]
        let line = SveaProfile.fastingLine(goals: goals, current: nil, week: week, now: now)
        XCTAssertEqual(line?.grants, [.journal])
        XCTAssertTrue(line?.text.contains("18:6") == true)
        XCTAssertTrue(line?.text.contains("1 at the 18 h goal") == true)
        XCTAssertNil(SveaProfile.fastingLine(goals: NutritionGoals(), current: nil, week: [], now: now))
    }

    func testRoadmapReleasesNewerThanTheWrittenStops() {
        XCTAssertTrue(NoopRoadmapItem.newer("12.2.3", than: "12.2.2"))
        XCTAssertTrue(NoopRoadmapItem.newer("12.3.0", than: "12.2.10"))
        XCTAssertFalse(NoopRoadmapItem.newer("12.2.2", than: "12.2.2"))
        XCTAssertFalse(NoopRoadmapItem.newer("12.1.9", than: "12.2.2"))
    }

    /// "Workout" is found and started like a sport, and stays out of the names a finished session can be given.
    func testAPlainWorkoutIsFoundBySearch() {
        for typed in ["workout", "start workout", "exercise"] {
            XCTAssertEqual(LogInput.results(typed, items: NoopLogActivity.sports).first?.item.name, WorkoutCatalog.unnamedSession, typed)
        }
        XCTAssertFalse(NoopSportGroups.all.flatMap(\.sports).contains(WorkoutCatalog.unnamedSession))
    }
}
