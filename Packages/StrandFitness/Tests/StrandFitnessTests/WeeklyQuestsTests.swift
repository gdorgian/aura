import XCTest
@testable import StrandFitness

final class WeeklyQuestsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// 2026-10-05 is a Monday; the plan is made for the week of 2026-11-30 (day 56).
    private func day(_ n: Int, hour: Double = 18) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
            .addingTimeInterval(hour * 3600)
    }

    private let planDay = 56

    private func run(_ d: Int, km: Double = 5, min: Double = 30) -> PeriodGoal.Session {
        PeriodGoal.Session(start: day(d), durationS: min * 60, distanceM: km * 1000, climbM: 0, sport: "Running")
    }

    private func lift(_ d: Int) -> PeriodGoal.Session {
        PeriodGoal.Session(start: day(d), durationS: 3600, distanceM: 0, climbM: 0, sport: "Strength")
    }

    /// Eight weeks of runs on Monday, Wednesday and Friday, lifts on Tuesday, nights asleep at 23:00
    /// for 7.5 h, and 8,000 steps a day.
    private func steady(onsetHour: (Int) -> Double = { _ in 23 }) -> WeeklyQuests.Inputs {
        var sessions: [PeriodGoal.Session] = []
        var nights: [WeeklyQuests.Night] = []
        var days: [WeeklyQuests.Day] = []
        for d in 0..<planDay {
            let weekday = d % 7
            if [0, 2, 4].contains(weekday) { sessions.append(run(d, km: 5 + Double(d % 3))) }
            if weekday == 1 { sessions.append(lift(d)) }
            nights.append(.init(onset: day(d, hour: onsetHour(d)), asleepMin: 450))
            days.append(.init(date: day(d, hour: 0), strain: Double(d % 4) * 4 + 4, steps: 8000 + (d % 5) * 300))
        }
        return .init(sessions: sessions, liftSport: "Strength", nights: nights, days: days, lowRecovery: [])
    }

    private func plan(_ inputs: WeeklyQuests.Inputs, at d: Int? = nil, previous: WeeklyQuests.Week? = nil,
                      outcomes: [WeeklyQuests.Outcome] = [], firstEver: Bool = false) -> WeeklyQuests.Week {
        WeeklyQuests.plan(inputs, now: day(d ?? planDay, hour: 9), previous: previous, outcomes: outcomes,
                          firstEver: firstEver, calendar: cal)
    }

    func testNoHistoryGetsTheStarterSet() {
        let inputs = WeeklyQuests.Inputs(sessions: [], liftSport: "Strength", nights: [], days: [], lowRecovery: [])
        let w = plan(inputs)
        XCTAssertTrue(w.starter)
        XCTAssertEqual(w.quests.map(\.tier), [.bronze, .silver, .gold])
        XCTAssertEqual(w.quests.first?.kind, .sessions)
        XCTAssertEqual(w.quests.first?.target, 1)
    }

    func testStarterGoldStaysAboveBronzeWhenCutShort() {
        let inputs = WeeklyQuests.Inputs(sessions: [], liftSport: "Strength", nights: [], days: [], lowRecovery: [])
        let w = plan(inputs, at: planDay + 4, firstEver: true)  // Friday: three days left
        XCTAssertTrue(w.starter)
        XCTAssertEqual(w.quests[0].target, 1)
        XCTAssertEqual(w.quests[2].target, 2)
    }

    func testThreeQuestsFromThreeAreasWithRisingTargets() {
        let w = plan(steady())
        XCTAssertFalse(w.starter)
        XCTAssertEqual(w.quests.map(\.tier), [.bronze, .silver, .gold])
        XCTAssertEqual(Set(w.quests.map(\.area)).count, 3, "\(w.quests)")
        for q in w.quests where q.kind.isDayCount { XCTAssertLessThanOrEqual(q.target, 7) }
    }

    func testTargetsNeverPassTheBestWeekByMuch() {
        let inputs = steady()
        let c = WeeklyQuests.candidates(inputs, before: day(planDay, hour: 0), calendar: cal)
        let sessions = try! XCTUnwrap(c.first { $0.kind == .sessions })
        XCTAssertEqual(sessions.weeks.max(), 4)
        let gold = WeeklyQuests.target(sessions, tier: .gold, bias: 0.1, comeback: false)!
        XCTAssertLessThanOrEqual(gold, 5)
        let bronze = WeeklyQuests.target(sessions, tier: .bronze, bias: 0, comeback: false)!
        XCTAssertLessThan(bronze, gold)
    }

    func testASlippedBedtimeBecomesTheGoldComeback() {
        // Asleep by 23:00 for six weeks, then past 01:00 for the last two.
        let inputs = steady { d in d >= self.planDay - 14 ? 25.25 : 23 }
        let w = plan(inputs)
        let gold = try! XCTUnwrap(w.quests.first { $0.tier == .gold })
        guard case .earlyNights = gold.kind else { return XCTFail("gold was \(gold.kind)") }
        XCTAssertTrue(gold.comeback)
        XCTAssertGreaterThanOrEqual(gold.target, 4)
    }

    func testTheSameWeekPlansTheSameWay() {
        XCTAssertEqual(plan(steady()), plan(steady()))
    }

    func testLastWeeksKindIsNotRepeatedAtTheSameTier() {
        let first = plan(steady())
        let next = WeeklyQuests.plan(steady(), now: day(planDay + 7, hour: 9), previous: first, outcomes: [],
                                     firstEver: false, calendar: cal)
        for tier in WeeklyQuests.Tier.allCases {
            let a = first.quests.first { $0.tier == tier }?.kind, b = next.quests.first { $0.tier == tier }?.kind
            XCTAssertNotEqual(a, b, "tier \(tier) repeated")
        }
    }

    func testAFirstWeekStartedOnThursdayIsCutToTheDaysLeft() {
        let full = plan(steady())
        let late = plan(steady(), at: planDay + 3, firstEver: true)
        XCTAssertEqual(full.quests.map(\.kind), late.quests.map(\.kind))
        for (a, b) in zip(full.quests, late.quests) { XCTAssertLessThanOrEqual(b.target, a.target) }
        for q in late.quests where q.kind.isDayCount { XCTAssertLessThanOrEqual(q.target, 4) }
    }

    func testTwoLowMorningsEaseTheTrainingQuests() {
        var inputs = steady()
        let week = WeeklyQuests.Week(start: day(planDay, hour: 0), quests: [
            .init(kind: .sessions, tier: .bronze, target: 2),
            .init(kind: .minutes, tier: .silver, target: 150 * 60),
            .init(kind: .longNights(minutes: 420), tier: .gold, target: 5),
        ])
        XCTAssertEqual(WeeklyQuests.eased(week, inputs: inputs, now: day(planDay + 2), calendar: cal), week)
        inputs.lowRecovery = [day(planDay, hour: 0), day(planDay + 1, hour: 0)]
        let eased = WeeklyQuests.eased(week, inputs: inputs, now: day(planDay + 2), calendar: cal)
        XCTAssertEqual(eased.quests[0], week.quests[0], "bronze stays")
        XCTAssertTrue(eased.quests[1].eased)
        XCTAssertEqual(eased.quests[1].target, 90 * 60)
        XCTAssertEqual(eased.quests[2], week.quests[2], "sleep is not training load")
    }

    func testFinishingEveryBronzeRaisesIt() {
        let weeks = (0..<4).map { day($0 * 7, hour: 0) }
        let all = weeks.map { WeeklyQuests.Outcome(weekStart: $0, tier: .bronze, done: true) }
        XCTAssertEqual(WeeklyQuests.drift(all)[.bronze], 0.1)
        let none = weeks.map { WeeklyQuests.Outcome(weekStart: $0, tier: .gold, done: false) }
        XCTAssertEqual(WeeklyQuests.drift(none)[.gold], -0.1)
        XCTAssertNil(WeeklyQuests.drift(Array(all.prefix(2)))[.bronze], "needs three weeks")
    }

    func testOneSwapAWeek() {
        let inputs = steady()
        let w = plan(inputs)
        let swapped = WeeklyQuests.swap(w, tier: .silver, inputs: inputs, outcomes: [], now: day(planDay + 1), calendar: cal)
        XCTAssertTrue(swapped.swapUsed)
        XCTAssertNotEqual(swapped.quests[1].kind, w.quests[1].kind)
        XCTAssertEqual(swapped.quests[0], w.quests[0])
        let again = WeeklyQuests.swap(swapped, tier: .gold, inputs: inputs, outcomes: [], now: day(planDay + 1), calendar: cal)
        XCTAssertEqual(again, swapped)
    }

    func testProgressCountsOnlyThisWeek() {
        var inputs = steady()
        inputs.sessions.append(run(planDay))
        inputs.sessions.append(run(planDay + 2))
        let q = WeeklyQuests.Quest(kind: .sessions, tier: .bronze, target: 2)
        let done = WeeklyQuests.done(q, weekStart: day(planDay, hour: 0), inputs: inputs, calendar: cal)
        XCTAssertEqual(done, 2)
        XCTAssertTrue(WeeklyQuests.isComplete(q, done: done))
    }

    func testAHardWeekNeedsLowMorningsAndASession() {
        let week = cal.dateInterval(of: .weekOfYear, for: day(planDay))!
        let low = Set((0..<3).map { day(planDay + $0, hour: 0) })
        XCTAssertTrue(SurpriseChest.isHardWeek(week, lowRecovery: low, sessions: [run(planDay + 1)]))
        XCTAssertFalse(SurpriseChest.isHardWeek(week, lowRecovery: low, sessions: []), "resting through it earns nothing")
        XCTAssertFalse(SurpriseChest.isHardWeek(week, lowRecovery: Set(low.prefix(2)), sessions: [run(planDay + 1)]))
        XCTAssertFalse(SurpriseChest.isHardWeek(week, lowRecovery: low, sessions: [run(planDay + 7)]), "a session next week is not this week")
    }

    func testANapIsNotANight() {
        let nights = [WeeklyQuests.Night(onset: day(planDay, hour: 23), asleepMin: 420),
                      WeeklyQuests.Night(onset: day(planDay + 1, hour: 14), asleepMin: 30)]
        let week = cal.dateInterval(of: .weekOfYear, for: day(planDay))!
        let got = WeeklyQuests.nightsIn(week, nights, calendar: cal)
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.asleepMin, 420)
    }
    // MARK: Water

    /// `steady()` with water logged every day, hit on five of seven (Monday to Friday).
    private func withWater() -> WeeklyQuests.Inputs {
        var inputs = steady()
        inputs.days = inputs.days.enumerated().map { i, d in
            var out = d
            out.water = i % 7 < 5 ? 0.95 : 0.6
            return out
        }
        return inputs
    }

    func testWaterDaysCountOnlyLoggedDaysAtEightyPercent() {
        let week = cal.dateInterval(of: .weekOfYear, for: day(0))!
        let q = WeeklyQuests.Quest(kind: .waterDays, tier: .bronze, target: 4)
        XCTAssertEqual(WeeklyQuests.done(q, weekStart: week.start, inputs: withWater(), calendar: cal), 5)
        // Two logged days are too few to read; without water there is no candidate at all.
        XCTAssertEqual(WeeklyQuests.done(q, weekStart: week.start, inputs: steady(), calendar: cal), 0)
        let c = WeeklyQuests.candidates(steady(), before: day(planDay, hour: 0), calendar: cal)
        XCTAssertFalse(c.contains { $0.kind == .waterDays })
    }

    func testWaterIsOfferedAsItsOwnArea() {
        let c = WeeklyQuests.candidates(withWater(), before: day(planDay, hour: 0), calendar: cal)
        let water = try! XCTUnwrap(c.first { $0.kind == .waterDays })
        XCTAssertEqual(water.weeks, Array(repeating: 5, count: 8))
        XCTAssertEqual(WeeklyQuests.Kind.waterDays.area, .hydrate)
        let w = plan(withWater())
        XCTAssertEqual(Set(w.quests.map(\.area)).count, 3)
        for q in w.quests where q.kind == .waterDays { XCTAssertLessThanOrEqual(q.target, 6) }
    }

    /// Three days a week with 40 reps, one of them a plank only from the second week on.
    private func withTally(offers: Bool = true) -> WeeklyQuests.Inputs {
        var inputs = steady()
        inputs.offersTally = offers
        inputs.days = inputs.days.enumerated().map { i, d in
            var out = d
            if i % 7 < 3 { out.tallyReps = i % 7 == 2 ? 0 : 40 }
            return out
        }
        return inputs
    }

    func testTallyIsOfferedOnlyWhenAskedFor() {
        func kinds(_ i: WeeklyQuests.Inputs) -> [WeeklyQuests.Kind] {
            WeeklyQuests.candidates(i, before: day(planDay, hour: 0), calendar: cal).map(\.kind)
        }
        XCTAssertTrue(Set(kinds(withTally())).isSuperset(of: [.tallyReps, .tallyDays]))
        XCTAssertFalse(kinds(withTally(offers: false)).contains { [.tallyReps, .tallyDays].contains($0) })
        // Allowed, but this wearer never logged a set.
        var none = steady()
        none.offersTally = true
        XCTAssertFalse(kinds(none).contains { [.tallyReps, .tallyDays].contains($0) })
    }

    /// Goals turned off mid-week: a Tally quest already in the week still counts.
    func testATallyQuestCountsRepsAndDays() {
        let week = cal.dateInterval(of: .weekOfYear, for: day(0))!
        func done(_ k: WeeklyQuests.Kind) -> Double {
            WeeklyQuests.done(.init(kind: k, tier: .silver, target: 100), weekStart: week.start, inputs: withTally(offers: false), calendar: cal)
        }
        XCTAssertEqual(done(.tallyReps), 80)
        XCTAssertEqual(done(.tallyDays), 3)
        XCTAssertEqual(Set(plan(withTally()).quests.map(\.area)).count, 3)
    }

    /// All three quests pay one chest, 60 / 30 / 9 / 1 over the weeks (U-R), the same for a week every time.
    func testAllThreeChestOdds() {
        let weeks = (0..<20_000).map { Date(timeIntervalSince1970: 1_700_000_000 + Double($0) * 7 * 86_400) }
        var counts: [RewardChest.Tier: Int] = [:]
        for w in weeks { counts[WeeklyQuests.allThreeChest(weekStart: w), default: 0] += 1 }
        func share(_ t: RewardChest.Tier) -> Double { Double(counts[t] ?? 0) / Double(weeks.count) }
        XCTAssertEqual(share(.common), 0.60, accuracy: 0.02)
        XCTAssertEqual(share(.rare), 0.30, accuracy: 0.02)
        XCTAssertEqual(share(.epic), 0.09, accuracy: 0.01)
        XCTAssertEqual(share(.legendary), 0.01, accuracy: 0.005)
        XCTAssertEqual(WeeklyQuests.allThreeChest(weekStart: weeks[7]), WeeklyQuests.allThreeChest(weekStart: weeks[7]))
    }
}

final class PeriodGoalNaturalMetricTests: XCTestCase {
    func testASportIsCountedTheWayItIsDone() {
        XCTAssertEqual(PeriodGoal.naturalMetric(for: "Running"), .distance)
        XCTAssertEqual(PeriodGoal.naturalMetric(for: "Cycling"), .distance)
        XCTAssertEqual(PeriodGoal.naturalMetric(for: "Swimming"), .time)
        XCTAssertEqual(PeriodGoal.naturalMetric(for: "Dancing"), .time)
        XCTAssertEqual(PeriodGoal.naturalMetric(for: "Strength"), .sessions)
        XCTAssertEqual(PeriodGoal.naturalMetric(for: nil), .time)
    }


}
