import XCTest
@testable import StrandFitness

final class ActivityStreakTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// 2026-10-05 is a Monday.
    private func day(_ n: Int) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    private func read(trained: [Int], low: [Int] = [], paused: [Int] = [], rest: Int = 0, freezes: Int = 0,
                      today: Int) -> ActivityStreak.Reading {
        ActivityStreak.reading(.init(trained: Set(trained.map(day)), lowRecovery: Set(low.map(day)),
                                     paused: Set(paused.map(day)), restPerWeek: rest, freezesPerMonth: freezes),
                               today: day(today).addingTimeInterval(15 * 3600), calendar: cal)
    }

    func testNothingTrainedIsEmpty() {
        let r = read(trained: [], today: 3)
        XCTAssertEqual(r.current, 0)
        XCTAssertFalse(r.atRisk)
        XCTAssertTrue(r.days.isEmpty)
    }

    func testConsecutiveTrainingCounts() {
        let r = read(trained: [0, 1, 2, 3], today: 3)
        XCTAssertEqual(r.current, 4)
        XCTAssertEqual(r.longest, 4)
        XCTAssertEqual(r.since, day(0))
    }

    func testTodayPendingNeverBreaks() {
        let r = read(trained: [0, 1, 2], today: 3)
        XCTAssertEqual(r.current, 3)
        XCTAssertEqual(r.day(day(3), calendar: cal), .pending)
        XCTAssertTrue(r.atRisk)
        XCTAssertEqual(r.todayCover, ActivityStreak.Cover.none)
    }

    func testMissedDayBreaksWithNoAllowance() {
        let r = read(trained: [0, 1, 3], today: 3)
        XCTAssertEqual(r.day(day(2), calendar: cal), .missed)
        XCTAssertEqual(r.current, 1)
        XCTAssertEqual(r.longest, 2)
    }

    func testFreeRestDaysKeepAndCount() {
        let r = read(trained: [0, 2, 4], rest: 2, today: 4)
        XCTAssertEqual(r.day(day(1), calendar: cal), .rest)
        XCTAssertEqual(r.day(day(3), calendar: cal), .rest)
        XCTAssertEqual(r.current, 5)
        XCTAssertEqual(r.restLeftThisWeek, 0)
    }

    func testRestAllowanceResetsEachWeek() {
        // Week one rests Tue and Thu; Saturday is a third rest and breaks it; week two starts fresh.
        let r = read(trained: [0, 2, 4, 6, 8], rest: 2, today: 8)
        XCTAssertEqual(r.day(day(5), calendar: cal), .missed)
        XCTAssertEqual(r.day(day(7), calendar: cal), .rest)
        XCTAssertEqual(r.current, 3)
    }

    func testEarnedRestCountsWithoutSpendingAllowance() {
        let r = read(trained: [0, 2], low: [1], rest: 1, today: 2)
        XCTAssertEqual(r.day(day(1), calendar: cal), .earnedRest)
        XCTAssertEqual(r.current, 3)
        XCTAssertEqual(r.restLeftThisWeek, 1)
    }

    func testEarnedRestCoversToday() {
        let r = read(trained: [0, 1], low: [2], today: 2)
        XCTAssertEqual(r.todayCover, .earnedRest)
        XCTAssertFalse(r.atRisk)
        XCTAssertEqual(r.current, 3)
    }

    func testPauseHoldsWithoutAdding() {
        let r = read(trained: [0, 1, 6], paused: [2, 3, 4, 5], today: 6)
        XCTAssertEqual(r.current, 3)
        XCTAssertEqual(r.day(day(4), calendar: cal), .paused)
    }

    /// Away for two days before pausing: a pause laid over those days afterwards brings the run back.
    func testPauseLaidOverMissedDaysRestoresRun() {
        let broken = read(trained: [0, 1, 2], today: 5)
        XCTAssertEqual(broken.current, 0)
        let held = read(trained: [0, 1, 2], paused: [3, 4, 5], today: 5)
        XCTAssertEqual(held.current, 3)
        XCTAssertEqual(held.since, day(0))
        XCTAssertEqual(held.day(day(3), calendar: cal), .paused)
    }

    func testFreezeHoldsOncePerMonth() {
        let r = read(trained: [0, 2, 4], freezes: 1, today: 4)
        XCTAssertEqual(r.day(day(1), calendar: cal), .frozen)
        XCTAssertEqual(r.day(day(3), calendar: cal), .missed)
        XCTAssertEqual(r.current, 1)
        XCTAssertEqual(r.freezesLeftThisMonth, 0)
    }

    func testTodayCoveredByAllowanceIsNotAtRisk() {
        let r = read(trained: [0, 1], rest: 1, today: 2)
        XCTAssertEqual(r.todayCover, .rest)
        XCTAssertFalse(r.atRisk)
    }

    func testRestBeforeAnyRunIsIdle() {
        let r = read(trained: [0, 5], rest: 0, today: 5)
        XCTAssertEqual(r.day(day(1), calendar: cal), .missed)
        XCTAssertEqual(r.day(day(2), calendar: cal), .idle)
        XCTAssertEqual(r.current, 1)
    }

    func testMilestones() {
        XCTAssertEqual(ActivityStreak.nextMilestone(after: 0), 7)
        XCTAssertEqual(ActivityStreak.nextMilestone(after: 7), 14)
        XCTAssertEqual(ActivityStreak.nextMilestone(after: 1000), 1095)
    }
}

final class StreakChallengeTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ n: Int) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    private func read(_ trained: [Int], today: Int) -> ActivityStreak.Reading {
        ActivityStreak.reading(.init(trained: Set(trained.map(day)), restPerWeek: 0, freezesPerMonth: 0),
                               today: day(today).addingTimeInterval(15 * 3600), calendar: cal)
    }

    func testProgressThenComplete() {
        let c = StreakChallenge(base: 0, target: 7, reading: read([0, 1, 2], today: 2), now: day(2))
        XCTAssertEqual(c.state(read([0, 1, 2, 3, 4], today: 4), calendar: cal), .active(done: 5))
        XCTAssertEqual(c.state(read(Array(0...6), today: 6), calendar: cal), .complete)
    }

    func testBreakEndsIt() {
        let c = StreakChallenge(base: 0, target: 7, reading: read([0, 1, 2], today: 2), now: day(2))
        XCTAssertEqual(c.state(read([0, 1, 2, 4], today: 4), calendar: cal), .broken)
        XCTAssertEqual(c.state(read([0, 1, 2], today: 4), calendar: cal), .broken)
    }

    func testTodayPendingIsNotABreak() {
        let c = StreakChallenge(base: 0, target: 7, reading: read([0, 1, 2], today: 2), now: day(2))
        XCTAssertEqual(c.state(read([0, 1, 2], today: 3), calendar: cal), .active(done: 3))
    }

    func testAcceptedWithNoRunCountsTheNextOne() {
        let c = StreakChallenge(base: 0, target: 3, reading: read([], today: 5), now: day(5))
        XCTAssertNil(c.runStart)
        XCTAssertEqual(c.state(read([5, 6], today: 6), calendar: cal), .active(done: 2))
        XCTAssertEqual(c.state(read([5, 6, 7], today: 7), calendar: cal), .complete)
    }

    func testLegsAndComeback() {
        XCTAssertTrue(StreakChallenge.leg(for: 0, afterBreak: false) == (0, 7))
        XCTAssertTrue(StreakChallenge.leg(for: 9, afterBreak: false) == (7, 14))
        XCTAssertTrue(StreakChallenge.leg(for: 34, afterBreak: false) == (30, 50))
        XCTAssertTrue(StreakChallenge.leg(for: 1, afterBreak: true) == (0, 3))
        XCTAssertTrue(StreakChallenge.leg(for: 4, afterBreak: true) == (0, 7))
        XCTAssertTrue(StreakChallenge.leg(for: 1000, afterBreak: false) == (1000, 1095))
    }

    func testTwoOptionsAtEachEnd() {
        XCTAssertEqual(StreakChallenge.options(after: 3), [7, 14])
        XCTAssertEqual(StreakChallenge.options(after: 7), [14, 20])
        XCTAssertEqual(StreakChallenge.options(after: 14), [20, 30])
        XCTAssertEqual(StreakChallenge.options(after: 20), [30, 50])
        XCTAssertEqual(StreakChallenge.options(after: 730), [1000, 1095])
        XCTAssertEqual(StreakChallenge.options(after: 1095), [1460, 1825])
    }

    func testReachDate() {
        // Three kept, today not yet: four more days, today the first of them.
        XCTAssertEqual(StreakChallenge.reachDate(7, reading: read([0, 1, 2], today: 3), today: day(3), calendar: cal), day(6))
        // Today kept: four more after today.
        XCTAssertEqual(StreakChallenge.reachDate(7, reading: read([0, 1, 2], today: 2), today: day(2), calendar: cal), day(6))
        // Paused through day 5: the four days start on day 6.
        XCTAssertEqual(StreakChallenge.reachDate(7, reading: read([0, 1, 2], today: 3), today: day(3), pausedThrough: day(5), calendar: cal), day(9))
    }
}

final class ChestRollTests: XCTestCase {
    private let catalog = [RewardItem(id: "a", rarity: .common), RewardItem(id: "b", rarity: .rare),
                           RewardItem(id: "c", rarity: .epic), RewardItem(id: "d", rarity: .legendary)]

    private func chest(_ id: String, _ tier: RewardChest.Tier) -> RewardChest {
        RewardChest(id: id, tier: tier, reason: "", earnedAt: Date(timeIntervalSince1970: 0))
    }

    func testSameChestOpensTheSameWay() {
        let c = chest("ch-1-7", .rare)
        XCTAssertEqual(ChestRoll.roll(c, catalog: catalog, owned: [], freezesHeld: 0),
                       ChestRoll.roll(c, catalog: catalog, owned: [], freezesHeld: 0))
    }

    func testNeverAnOwnedItem() {
        for i in 0..<200 {
            if case let .item(id) = ChestRoll.roll(chest("x\(i)", .epic), catalog: catalog, owned: ["c", "d"], freezesHeld: 2) {
                XCTAssertFalse(["c", "d"].contains(id))
            }
        }
    }

    func testFullBankPaysAnItem() {
        for i in 0..<100 {
            XCTAssertNotEqual(ChestRoll.roll(chest("y\(i)", .common), catalog: catalog, owned: [], freezesHeld: 2), .freeze(1))
        }
    }

    func testEverythingOwnedPaysAFreeze() {
        XCTAssertEqual(ChestRoll.roll(chest("z", .rare), catalog: catalog, owned: ["a", "b", "c", "d"], freezesHeld: 2), .freeze(1))
    }

    func testBiggerChestsAreRarer() {
        func legendaries(_ tier: RewardChest.Tier) -> Int {
            (0..<400).filter { ChestRoll.roll(chest("t\($0)", tier), catalog: catalog, owned: [], freezesHeld: 2) == .item("d") }.count
        }
        XCTAssertEqual(legendaries(.common), 0)
        XCTAssertGreaterThan(legendaries(.legendary), legendaries(.rare))
    }
}

final class PeriodGoalTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func run(_ date: Date, km: Double, sport: String = "Running") -> PeriodGoal.Session {
        .init(start: date, durationS: km * 300, distanceM: km * 1000, climbM: km * 10, sport: sport)
    }

    func testWeekProgressAndPace() {
        let goal = PeriodGoal(period: .week, metric: .distance, sport: "Running", target: 28_000)
        // Mon 5 Oct to Sun 11 Oct; reading Thursday noon.
        let s = [run(at(2026, 10, 5), km: 8), run(at(2026, 10, 7), km: 6), run(at(2026, 10, 6), km: 20, sport: "Cycling")]
        let p = goal.progress(s, now: at(2026, 10, 8), calendar: cal)
        XCTAssertEqual(p.done, 14_000)
        XCTAssertEqual(p.daysLeft, 4)
        XCTAssertEqual(p.elapsed, 3.5 / 7, accuracy: 1e-9)
        XCTAssertEqual(p.expected, 14_000, accuracy: 1e-6)
        XCTAssertEqual(p.perDay, 3_500, accuracy: 1e-9)
        XCTAssertEqual(p.daily.count, 4)
        XCTAssertEqual(p.daily.last, 14_000)
    }

    func testAllSportsAndSessions() {
        let goal = PeriodGoal(period: .month, metric: .sessions, sport: nil, target: 12)
        let s = [run(at(2026, 10, 1), km: 5), run(at(2026, 10, 2), km: 30, sport: "Cycling"), run(at(2026, 9, 30), km: 5)]
        XCTAssertEqual(goal.progress(s, now: at(2026, 10, 3), calendar: cal).done, 2)
    }

    func testSuggestionsFromLastFourWeeks() {
        let s = (1...4).map { run(at(2026, 10, 5 - 7 * $0 + 1), km: 20) }
        let r = PeriodGoal.suggestions(period: .week, metric: .distance, sport: "Running", sessions: s,
                                       now: at(2026, 10, 8), calendar: cal)
        XCTAssertEqual(r?.steady, 20_000)
        XCTAssertEqual(r?.build, 22_000)
    }

    func testBuildIsAlwaysAStepAboveSteady() {
        let s = (1...4).map { run(at(2026, 10, 5 - 7 * $0 + 1), km: 3) }
        let r = PeriodGoal.suggestions(period: .week, metric: .distance, sport: "Running", sessions: s,
                                       now: at(2026, 10, 8), calendar: cal)
        XCTAssertEqual(r?.steady, 3_000)
        XCTAssertEqual(r?.build, 4_000)
    }

    func testNoHistoryNoSuggestion() {
        XCTAssertNil(PeriodGoal.suggestions(period: .week, metric: .time, sport: nil, sessions: [],
                                            now: at(2026, 10, 8), calendar: cal))
    }

    func testNiceRounding() {
        XCTAssertEqual(PeriodGoal.nice(23_400, .distance), 23_000)
        XCTAssertEqual(PeriodGoal.nice(1_230_000, .distance), 1_200_000)
        XCTAssertEqual(PeriodGoal.nice(3 * 3600 + 600, .time), 3 * 3600)
        XCTAssertEqual(PeriodGoal.nice(4.3, .sessions), 4)
    }
}
