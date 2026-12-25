import XCTest
@testable import StrandFitness

final class ProgressRulesTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ n: Int) -> Date {
        cal.date(byAdding: .day, value: n, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    /// Day states from a string: w worn, m missed, p pending.
    private func days(_ s: String) -> [WearDayStreak.WeekDay] {
        s.enumerated().map { i, c in
            WearDayStreak.WeekDay(date: day(i), day: c == "w" ? .worn : c == "m" ? .missed : .pending)
        }
    }

    func testRungsAndTheirChests() {
        XCTAssertEqual(ProgressRules.rungs(through: 100), [3, 7, 14, 20, 30, 50, 75, 100])
        XCTAssertEqual(ProgressRules.rungs(through: 1_500).suffix(3), [1_000, 1_095, 1_460])
        XCTAssertEqual(ProgressRules.nextRung(after: 0), 3)
        XCTAssertEqual(ProgressRules.nextRung(after: 1_000), 1_095)
        XCTAssertEqual(ProgressRules.chest(forRung: 3), nil)
        XCTAssertEqual(ProgressRules.chest(forRung: 7), .common)
        XCTAssertEqual(ProgressRules.chest(forRung: 14), nil)
        XCTAssertEqual(ProgressRules.chest(forRung: 30), .rare)
        XCTAssertEqual(ProgressRules.chest(forRung: 100), .epic)
        XCTAssertEqual(ProgressRules.chest(forRung: 365), .legendary)
        XCTAssertEqual(ProgressRules.chest(forRung: 730), .legendary)
        XCTAssertEqual(ProgressRules.chest(forRung: 500), nil)
    }

    func testEveryAlwaysOnTierIsARung() {
        for (i, t) in TrophyCatalog.alwaysOn.thresholds.enumerated() {
            XCTAssertTrue(ProgressRules.rungs(through: 2_000).contains(Int(t)))
            XCTAssertEqual(ProgressRules.alwaysOnTier(forRung: Int(t)), i + 1)
        }
    }

    func testTierChests() {
        let showUp = TrophyCatalog.named("show-up")!
        XCTAssertEqual((1...5).map { ProgressRules.chest(forTier: $0, of: showUp) }, [nil, .rare, .epic, .legendary, .legendary])
        XCTAssertNil(ProgressRules.chest(forTier: 1, of: TrophyCatalog.named("first-night")!))
        XCTAssertEqual(ProgressRules.chest(forTier: 1, of: TrophyCatalog.named("full-charge")!), .epic)
        XCTAssertNil(ProgressRules.chest(forTier: 2, of: TrophyCatalog.alwaysOn))
    }

    func testSportMedalsShareOneBannerAndBigOnesWaitForTheScreen() {
        typealias Medal = (id: String, tier: Int, day: Int)
        func cues(_ waiting: [Medal], momentWaits: Bool = false, screenFree: Bool = true) -> (banner: [String], full: String?) {
            let c = ProgressRules.sportCues(waiting, tier: { $0.tier }, date: { self.day($0.day) },
                                            momentWaits: momentWaits, screenFree: screenFree)
            return (c.banner.map(\.id), c.full?.id)
        }
        XCTAssertEqual((1...5).map { ProgressRules.takesScreen(tier: $0) }, [false, false, false, true, true])

        let small: [Medal] = [("walk", 1, 3), ("run", 3, 1), ("yoga", 1, 4)]
        XCTAssertEqual(cues(small).banner, ["run", "yoga", "walk"], "one banner, the highest tier leads, then the newest")
        XCTAssertNil(cues(small).full)

        let mixed: [Medal] = small + [("row", 4, 9), ("swim", 5, 2), ("golf", 4, 5)]
        XCTAssertEqual(cues(mixed).banner, ["run", "yoga", "walk"])
        XCTAssertEqual(cues(mixed).full, "swim")
        XCTAssertEqual(cues([("row", 4, 9), ("golf", 4, 5)]).full, "row")

        // A big trophy moment goes first, and a spent day waits: the banner still comes, the big medal is not handed out.
        XCTAssertNil(cues(mixed, momentWaits: true).full)
        XCTAssertNil(cues(mixed, screenFree: false).full)
        XCTAssertEqual(cues(mixed, momentWaits: true).banner, ["run", "yoga", "walk"])
        XCTAssertTrue(cues([]).banner.isEmpty)
        XCTAssertNil(cues([]).full)
    }

    func testARungAndItsTierAreOneMomentWithOneChest() {
        let m = ProgressRules.moments(awards: [ProgressAward(id: "always-on.2", date: day(99))],
                                      rungs: [.init(rung: 100, date: day(99))])
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].rung, 100)
        XCTAssertEqual(m[0].awards, ["always-on.2"])
        XCTAssertEqual(m[0].chest, ProgressRules.Chest(id: "sr-100", tier: .epic))
    }

    func testOneSessionIsOneMomentPayingItsBiggestChest() {
        let t = day(3)
        let m = ProgressRules.moments(awards: [ProgressAward(id: "show-up.2", date: t), ProgressAward(id: "tonnage.3", date: t),
                                               ProgressAward(id: "new-best.1", date: t), ProgressAward(id: "green-days.1", date: day(4))],
                                      rungs: [])
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m[0].awards, ["tonnage.3", "show-up.2", "new-best.1"])
        XCTAssertEqual(m[0].chest, ProgressRules.Chest(id: "tr-tonnage.3", tier: .epic))
        XCTAssertNil(m[1].chest)
    }

    // MARK: Wear run

    func testWornDaysCountAndReachRungs() {
        let r = WearRun.reading(days(String(repeating: "w", count: 8)), freezes: [], calendar: cal)
        XCTAssertEqual(r.current, 8)
        XCTAssertEqual(r.best, 8)
        XCTAssertEqual(r.rungsReached, [.init(rung: 3, date: day(2)), .init(rung: 7, date: day(6))])
        XCTAssertEqual(r.bestSteps.count, 8)
    }

    func testAFreezeHoldsAMissedDay() {
        let r = WearRun.reading(days("wwwmww"), freezes: [day(0)], calendar: cal)
        XCTAssertEqual(r.current, 5)
        XCTAssertEqual(r.frozen, [day(3)])
        XCTAssertEqual(r.freezesLeft, 0)
        XCTAssertNil(r.repair)
    }

    func testAFreezeEarnedLaterDoesNotHoldAnEarlierDay() {
        let r = WearRun.reading(days("wwmwwwwm"), freezes: [day(5)], calendar: cal)
        XCTAssertEqual(r.frozen, [day(7)])
    }

    func testAPausedDayHolds() {
        let r = WearRun.reading(days("wwmww"), freezes: [], paused: [day(2)], calendar: cal)
        XCTAssertEqual(r.current, 4)
        XCTAssertNil(r.repair)
    }

    func testThreeOfFiveRepairsTheRun() {
        let r = WearRun.reading(days("wwwwwmwmww"), freezes: [], calendar: cal)
        XCTAssertNil(r.repair)
        XCTAssertEqual(r.current, 8)
        XCTAssertEqual(r.best, 8)
    }

    func testAnOpenRepairShowsTheRunItWouldRestore() {
        let r = WearRun.reading(days("wwwwwmwp"), freezes: [], calendar: cal)
        XCTAssertEqual(r.current, 5)
        XCTAssertEqual(r.repair, WearRun.Repair(held: 5, since: day(5), worn: 1, daysLeft: 4))
    }

    func testAFailedRepairStartsAgainFromTheDaysSince() {
        let r = WearRun.reading(days("wwwwwmwmmmw"), freezes: [], calendar: cal)
        XCTAssertNil(r.repair)
        XCTAssertEqual(r.current, 1)
        XCTAssertEqual(r.best, 5)
    }

    func testRungsArePaidOnceInALifetime() {
        let r = WearRun.reading(days("wwwmmmmwwww"), freezes: [], calendar: cal)
        XCTAssertEqual(r.rungsReached.map(\.rung), [3])
        XCTAssertEqual(r.rungsReached.first?.date, day(2))
    }

    func testLateHistoryIsNotNews() {
        let last = day(400).addingTimeInterval(15 * 3_600)
        XCTAssertTrue(ProgressRules.isNews(day(400), lastEvaluated: last, calendar: cal))
        XCTAssertTrue(ProgressRules.isNews(day(399), lastEvaluated: last, calendar: cal), "A day of slack for a late sync")
        XCTAssertFalse(ProgressRules.isNews(day(398), lastEvaluated: last, calendar: cal))
        XCTAssertFalse(ProgressRules.isNews(day(0), lastEvaluated: last, calendar: cal))
        XCTAssertTrue(ProgressRules.isNews(day(0), lastEvaluated: nil, calendar: cal))
    }

    // MARK: Wear run past the read span

    /// Reads `plan` one day at a time through a 400-day span, each reading seeded by the last, as the store does.
    private func slide(_ plan: String, freezes: [Date] = []) -> (last: WearRun.Reading, rungs: [ProgressRules.RungReached]) {
        let all = days(plan)
        var seed: WearRun.Seed?
        var rungs: [ProgressRules.RungReached] = []
        var last: WearRun.Reading!
        for i in all.indices {
            let span = Array(all[max(0, i - 399)...i])
            last = WearRun.reading(span, freezes: freezes, seed: seed, seedBefore: day(i - 30), calendar: cal)
            seed = last.seed
            for r in last.rungsReached where !rungs.contains(where: { $0.rung == r.rung }) { rungs.append(r) }
        }
        return (last, rungs)
    }

    func testARunLongerThanTheSpanKeepsCounting() {
        let (r, rungs) = slide(String(repeating: "w", count: 800))
        XCTAssertEqual(r.current, 800)
        XCTAssertEqual(r.best, 800)
        XCTAssertEqual(rungs.first { $0.rung == 730 }?.date, day(729))
        XCTAssertEqual(rungs.map(\.rung), ProgressRules.rungs(through: 800), "each rung once")
        XCTAssertEqual(r.bestSteps.map(\.amount).max(), 800)
    }

    func testTheRunDoesNotDropAsTheSpanSlides() {
        let plan = String(repeating: "w", count: 450)
        let all = days(plan)
        let seeded = slide(String(repeating: "w", count: 449)).last.seed
        let r = WearRun.reading(Array(all[50...449]), freezes: [], seed: seeded, calendar: cal)
        XCTAssertEqual(r.current, 450)
        let unseeded = WearRun.reading(Array(all[50...449]), freezes: [], calendar: cal)
        XCTAssertEqual(unseeded.current, 400, "without the seed the span caps it")
    }

    func testABreakAfterTheSeedStartsAgainAndKeepsTheBest() {
        let (r, _) = slide(String(repeating: "w", count: 500) + "mmmmmm" + "ww")
        XCTAssertEqual(r.current, 2)
        XCTAssertEqual(r.best, 500)
        XCTAssertNil(r.repair)
    }

    func testAFreezeSpentBeforeTheSeedIsNotSpentAgain() {
        // One freeze, earned on day 0, holds day 100; a second miss on day 600 then opens a repair.
        let plan = String(repeating: "w", count: 100) + "m" + String(repeating: "w", count: 499) + "m" + "w"
        let (r, _) = slide(plan, freezes: [day(0)])
        XCTAssertEqual(r.freezesLeft, 0)
        XCTAssertEqual(r.repair?.held, 599)
        XCTAssertEqual(r.current, 599)
    }

    func testDaysNobodyReadBetweenTheSeedAndTheSpanBreakTheRun() {
        let seed = WearRun.Seed(day: day(0), run: 40, best: 40, bestDay: day(0), spent: 0)
        let r = WearRun.reading(Array(days("wwwwww")[3...]), freezes: [], seed: seed, calendar: cal)
        XCTAssertEqual(r.current, 3)
        XCTAssertEqual(r.best, 40)
    }

    // MARK: Back at It

    func testThreeDaysBackAfterABreakEarnBackAtIt() {
        // Five worn, the repair window passes on day 8, then three days back.
        let r = WearRun.reading(days("wwwwwmmmm" + "www"), freezes: [], calendar: cal)
        XCTAssertEqual(r.comebackSteps.map(\.amount), [1, 2, 3])
        XCTAssertEqual(r.comebackSteps.last?.date, day(11))
        XCTAssertNil(r.comeback, "earned: nothing left to show")
        let p = TrophyEngine.progress(TrophyCatalog.backAtIt, events: r.comebackSteps, calendar: cal)
        XCTAssertEqual(p.crossed, [day(11)])
        XCTAssertEqual(ProgressRules.moments(awards: p.awards, rungs: []).first?.chest,
                       ProgressRules.Chest(id: "tr-back-at-it.1", tier: .common))
    }

    func testTheWayBackCountsTheDaysBack() {
        XCTAssertEqual(WearRun.reading(days("wwwwwmmmm"), freezes: [], calendar: cal).comeback, 0)
        XCTAssertEqual(WearRun.reading(days("wwwwwmmmm" + "ww"), freezes: [], calendar: cal).comeback, 2)
        XCTAssertEqual(WearRun.reading(days("wwwwwmmmm" + "wwp"), freezes: [], calendar: cal).comeback, 2)
    }

    func testBackAtItOpensOnlyWhenTheRepairWindowHasPassed() {
        let open = WearRun.reading(days("wwwwwmmm"), freezes: [], calendar: cal)
        XCTAssertNotNil(open.repair)
        XCTAssertNil(open.comeback)
        XCTAssertTrue(open.comebackSteps.isEmpty)
        let repaired = WearRun.reading(days("wwwwwmwmww"), freezes: [], calendar: cal)
        XCTAssertNil(repaired.comeback)
        XCTAssertTrue(repaired.comebackSteps.isEmpty)
        // A miss before any run is no break.
        XCTAssertNil(WearRun.reading(days("mmmmmmww"), freezes: [], calendar: cal).comeback)
    }

    func testASecondBreakPaysNothingMore() {
        let r = WearRun.reading(days("wwwwwmmmm" + "www" + "mmmm" + "wwwww"), freezes: [], calendar: cal)
        XCTAssertEqual(r.comebackSteps.map(\.amount), [1, 2, 3])
        XCTAssertNil(r.comeback)
    }

    func testAComebackShortOfThreeCarriesToTheNextBreak() {
        let r = WearRun.reading(days("wwwwwmmmm" + "ww" + "mmmm" + "www"), freezes: [], calendar: cal)
        XCTAssertEqual(r.comebackSteps.map(\.amount), [1, 2, 3])
        XCTAssertEqual(r.comebackSteps.last?.date, day(17))
    }

    func testBackAtItOutlivesTheSeed() {
        let (r, _) = slide("wwwwwmmmm" + "www" + String(repeating: "w", count: 500))
        XCTAssertEqual(r.comebackSteps.last, TrophyEvent(date: day(11), amount: 3))
        XCTAssertNil(r.comeback)
        // A break waiting at the seed's day stays open after it.
        let (open, _) = slide(String(repeating: "w", count: 40) + "mmmm" + String(repeating: "p", count: 40))
        XCTAssertEqual(open.comeback, 0)
    }

    func testBackfillMarksEveryRungPassedAsSeen() {
        let wear = WearRun.reading(days(String(repeating: "w", count: 31)), freezes: [], calendar: cal)
        let b = ProgressRules.backfill(awards: [ProgressAward(id: "always-on.1", date: day(29))], wear: wear)
        XCTAssertEqual(b.rungsSeen, [3, 7, 14, 20, 30])
        XCTAssertEqual(b.awards.map(\.id), ["always-on.1"])
    }
}

final class UnlockRulesTests: XCTestCase {
    private let catalog = [RewardItem(id: "a", rarity: .common), RewardItem(id: "b", rarity: .rare),
                           RewardItem(id: "c", rarity: .epic), RewardItem(id: "d", rarity: .legendary)]
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + Double(n) * 86_400) }

    private func chest(_ id: String, _ tier: RewardChest.Tier = .common) -> RewardChest {
        RewardChest(id: id, tier: tier, reason: "", earnedAt: day(0))
    }

    func testTheFirstStreakChestIsAFreeze() {
        XCTAssertEqual(ChestRoll.roll(chest("sr-7"), catalog: catalog, owned: [], freezesHeld: 0), .freeze(1))
        XCTAssertNotEqual(ChestRoll.roll(chest("sr-7"), catalog: catalog, owned: [], freezesHeld: 2), .freeze(1))
    }

    func testTheFifthChestAfterFourWithoutALookIsALook() {
        for i in 0..<300 {
            let r = ChestRoll.roll(chest("p\(i)"), catalog: catalog, owned: [], freezesHeld: 0, dry: 4)
            guard case .item = r else { return XCTFail("chest p\(i) gave \(r)") }
        }
        // Without the protection some of the same chests give a freeze.
        XCTAssertTrue((0..<300).contains { ChestRoll.roll(chest("p\($0)"), catalog: catalog, owned: [], freezesHeld: 0) == .freeze(1) })
    }

    func testBadLuckNeverGivesADuplicate() {
        XCTAssertEqual(ChestRoll.roll(chest("q"), catalog: catalog, owned: ["a", "b", "c", "d"], freezesHeld: 0, dry: 9), .freeze(1))
        for i in 0..<100 {
            XCTAssertEqual(ChestRoll.roll(chest("r\(i)"), catalog: catalog, owned: ["a", "b", "c"], freezesHeld: 0, dry: 4), .item("d"))
        }
    }

    func testDryRunCountsOpenedChestsSinceTheLastLook() {
        func opened(_ id: String, _ n: Int, _ r: Reward) -> RewardChest {
            var c = chest(id); c.openedAt = day(n); c.reward = r; return c
        }
        let chests = [opened("1", 1, .freeze(1)), opened("2", 2, .item("a")), opened("3", 3, .freeze(1)),
                      chest("4"), opened("5", 5, .freeze(2))]
        XCTAssertEqual(ChestRoll.dryRun(chests), 2)
        XCTAssertEqual(ChestRoll.dryRun([]), 0)
    }

    func testNewOddsFromThePlan() {
        XCTAssertEqual(ChestRoll.weights, [[80, 18, 2, 0], [40, 48, 11, 1], [0, 50, 42, 8], [0, 0, 60, 40]])
    }

    func testTimeKeysCountDaysWithDataNotCalendarDays() {
        // 120 days with data spread over a year with gaps, some days twice.
        let data = (0..<120).map { day($0 * 3) } + [day(0).addingTimeInterval(3_600)]
        let keys = TimeKeys.reached(data, calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(keys.map(\.id), ["tk-30", "tk-100"])
        XCTAssertEqual(keys.last?.date, Calendar(identifier: .gregorian).startOfDay(for: day(99 * 3)))
        XCTAssertEqual(TimeKeys.next(after: 120), 365)
        XCTAssertEqual(TimeKeys.next(after: 1_000), 1_095)
    }

    func testYearlyKeysPastAThousandDays() {
        let data = (0..<1_500).map { day($0) }
        XCTAssertEqual(TimeKeys.reached(data, calendar: Calendar(identifier: .gregorian)).map(\.id).suffix(3), ["tk-1000", "tk-1095", "tk-1460"])
    }
}
