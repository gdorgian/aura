import XCTest
import WhoopStore
import StrandFitness
@testable import NOOP_Staging

/// The first launch with the progression (plan U6): nothing a wearer had is lost or replayed, and exactly one
/// Welcome chest comes.
final class NoopProgressStoreTests: XCTestCase {

    private var suites: [String] = []

    override func tearDownWithError() throws {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func freshDefaults() throws -> (UserDefaults, String) {
        let name = "progress-test-\(UUID().uuidString)"
        suites.append(name)
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    private func day(_ n: Int) -> Date { Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(n) * 86_400) }

    private func chest(_ id: String, opened: Bool) throws -> Any {
        var c = RewardChest(id: id, tier: .rare, reason: "test", earnedAt: day(1))
        if opened { c.openedAt = day(2); c.reward = .item("orb-dawn") }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(c))
    }

    /// A 12.2.5 wearer who opted in: chests (one waiting), owned looks, a 23-day streak already celebrated.
    private func optedIn(_ d: UserDefaults) throws {
        let record: [String: Any] = [
            "goals": [], "restPerWeek": 2, "pauses": [], "owned": ["orb-dawn", "ocean"],
            "chests": [try chest("ch-1-14", opened: true), try chest("q-5-1", opened: false)],
            "freezeBank": [day(3).timeIntervalSinceReferenceDate],
            "goalsOn": true, "streaksOn": true, "startDay": day(0).timeIntervalSinceReferenceDate,
            "questsFrom": day(0).timeIntervalSinceReferenceDate, "chestsFrom": day(0).timeIntervalSinceReferenceDate,
        ]
        d.set(try JSONSerialization.data(withJSONObject: record), forKey: "noop.goals.v1")
        d.set(["ch-1-14"], forKey: "noop.chests.presented")
        d.set(14, forKey: "noop.goals.celebrated")
        d.set(23, forKey: "noop.goals.seenStreak")
        d.set("ocean", forKey: "noop.flame.skin")
        d.set("orb-dawn", forKey: "noop.orb.skin")
    }

    /// The engine's view of a long history: tiers already crossed and a 40-day wear run.
    private func history() -> (trophies: [TrophyProgress], wear: WearRun.Reading, keys: [ProgressAward]) {
        let cal = Calendar(identifier: .gregorian)
        let nights = (0..<160).map { TrophyEvent(date: day($0)) }
        let worn = (0..<40).map { WearDayStreak.WeekDay(date: day($0), day: .worn) }
        let wear = WearRun.reading(worn, freezes: [], calendar: cal)
        let trophies = TrophyEngine.evaluate(["full-nights": nights, "always-on": wear.bestSteps, "first-night": [nights[0]]],
                                             calendar: cal)
        return (trophies, wear, TimeKeys.reached(nights.map(\.date), calendar: cal))
    }

    private func goalsRecord(_ d: UserDefaults) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(d.data(forKey: "noop.goals.v1"))) as? [String: Any])
    }

    private func chestIds(_ d: UserDefaults) throws -> [String] {
        (try goalsRecord(d)["chests"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    @MainActor func testAnOptedInWearerKeepsEverythingAndGetsOneWelcomeChest() throws {
        let (d, name) = try freshDefaults()
        try optedIn(d)
        let before = try XCTUnwrap(d.persistentDomain(forName: name))
        let goalsBefore = try goalsRecord(d)

        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        let h = history()
        store.settle(trophies: h.trophies, wear: h.wear, timeKeys: h.keys, training: nil)

        // Every key the wearer had is unchanged, apart from the goals record gaining the Welcome chest.
        let after = try XCTUnwrap(d.persistentDomain(forName: name))
        for (key, value) in before where key != "noop.goals.v1" {
            XCTAssertEqual(after[key] as? NSObject, value as? NSObject, key)
        }
        let goalsAfter = try goalsRecord(d)
        for key in ["owned", "freezeBank", "goalsOn", "streaksOn", "startDay", "restPerWeek"] {
            XCTAssertEqual(goalsAfter[key] as? NSObject, goalsBefore[key] as? NSObject, key)
        }
        XCTAssertEqual(try chestIds(d), ["ch-1-14", "q-5-1", ProgressRules.welcomeChestId])
        XCTAssertEqual(goals.unopened.map(\.id), ["q-5-1", ProgressRules.welcomeChestId], "The waiting chest still waits")

        // History is saved with its real dates, and nothing plays for it.
        XCTAssertEqual(store.awarded["full-nights.2"], day(149))
        XCTAssertEqual(store.awarded["always-on.1"], Calendar(identifier: .gregorian).startOfDay(for: day(19)))
        XCTAssertTrue(store.moments.isEmpty)

        // A second launch reads the same history: still one Welcome chest, still nothing to play.
        let again = NoopProgressStore(defaults: d, goals: NoopGoalsStore(defaults: d, replaced: { false }), replaced: { false })
        again.settle(trophies: h.trophies, wear: h.wear, timeKeys: h.keys, training: nil)
        XCTAssertEqual(try chestIds(d).filter { $0 == ProgressRules.welcomeChestId }.count, 1)
        XCTAssertTrue(again.moments.isEmpty)
    }

    @MainActor func testAWearerWhoNeverOptedInGetsTheWelcomeChestAndNothingElseChanges() throws {
        let (d, name) = try freshDefaults()
        d.set("Aura", forKey: "noop.appIcon")
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        store.settle(trophies: history().trophies, wear: history().wear, timeKeys: [], training: nil)

        XCTAssertEqual(d.string(forKey: "noop.appIcon"), "Aura")
        XCTAssertEqual(try chestIds(d), [ProgressRules.welcomeChestId])
        XCTAssertEqual(try goalsRecord(d)["goalsOn"] as? Bool, false, "Goals stay opt-in")
        XCTAssertTrue(store.moments.isEmpty)
        XCTAssertNotNil(d.persistentDomain(forName: name)?[NoopProgressStore.trophiesKey])
    }

    /// The training streak is a closed record: its best is kept up on every run and never lowered.
    @MainActor func testTheTrainingStreakBestIsKeptAsARecord() throws {
        let (d, _) = try freshDefaults()
        let cal = Calendar(identifier: .gregorian)
        let trained = Set((0..<41).map { day($0) })
        let reading = ActivityStreak.reading(.init(trained: trained, restPerWeek: 0, freezesPerMonth: 0), today: day(41), calendar: cal)
        let store = NoopProgressStore(defaults: d, goals: NoopGoalsStore(defaults: d, replaced: { false }), replaced: { false })
        store.settle(trophies: [], wear: nil, timeKeys: [], training: reading)
        XCTAssertEqual(store.trainingBest, 41)
        store.settle(trophies: [], wear: nil, timeKeys: [], training: nil)
        let reloaded = NoopProgressStore(defaults: d, goals: NoopGoalsStore(defaults: d, replaced: { false }), replaced: { false })
        XCTAssertEqual(reloaded.trainingBest, 41)
        let longer = ActivityStreak.reading(.init(trained: Set((0..<50).map { day($0) }), restPerWeek: 0, freezesPerMonth: 0),
                                            today: day(50), calendar: cal)
        reloaded.settle(trophies: [], wear: nil, timeKeys: [], training: longer)
        XCTAssertEqual(reloaded.trainingBest, 50, "a longer run raises the record")
        reloaded.settle(trophies: [], wear: nil, timeKeys: [], training: reading)
        XCTAssertEqual(reloaded.trainingBest, 50, "a shorter one never lowers it")
    }

    @MainActor func testAfterTheFirstRunANewRungIsOneMomentWithOneChest() throws {
        let (d, _) = try freshDefaults()
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        let cal = Calendar(identifier: .gregorian)
        func run(_ n: Int) -> WearRun.Reading {
            WearRun.reading((0..<n).map { WearDayStreak.WeekDay(date: day($0), day: .worn) }, freezes: [], calendar: cal)
        }
        store.settle(trophies: [], wear: run(29), timeKeys: [], training: nil, now: day(28))
        let thirty = run(30)
        let trophies = TrophyEngine.evaluate(["always-on": thirty.bestSteps], calendar: cal)
        store.settle(trophies: trophies, wear: thirty, timeKeys: [], training: nil, now: day(29))

        XCTAssertEqual(store.moments.count, 1)
        XCTAssertEqual(store.moments.first?.rung, 30)
        // Always On's Tier I (20 days) was crossed before the last run, so it is saved quietly; the rung plays alone.
        XCTAssertEqual(store.moments.first?.awards, [])
        XCTAssertEqual(goals.chests.filter { $0.id.hasPrefix("sr-") }.map(\.id), ["sr-30"])
        XCTAssertEqual(goals.chests.first { $0.id == "sr-30" }?.tier, .rare)

        store.markSeen(try XCTUnwrap(store.moments.first))
        XCTAssertTrue(store.moments.isEmpty)
        // The same reading again pays nothing more.
        store.settle(trophies: trophies, wear: thirty, timeKeys: [], training: nil, now: day(30))
        XCTAssertEqual(goals.chests.filter { $0.id == "sr-30" }.count, 1)
        XCTAssertTrue(store.moments.isEmpty)
    }

    /// History that turns up late (a page opened for the first time, an import) is saved quietly; today's pays.
    @MainActor func testLateHistoryPaysNothingAndPlaysNothing() throws {
        let (d, _) = try freshDefaults()
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        let cal = Calendar(identifier: .gregorian)
        store.settle(trophies: [], wear: nil, timeKeys: [], training: nil, now: day(400))
        // Old rungs arrive with the first wear reading, and an old Tier II with a late source.
        let wear = WearRun.reading((0..<100).map { WearDayStreak.WeekDay(date: day($0), day: .worn) }, freezes: [], calendar: cal)
        let old = TrophyEngine.evaluate(["show-up": (0..<150).map { TrophyEvent(date: day($0)) }], calendar: cal)
        store.settle(trophies: old, wear: wear, timeKeys: [], training: nil, now: day(400))
        XCTAssertEqual(store.awarded["show-up.2"], day(149))
        XCTAssertTrue(store.moments.isEmpty)
        XCTAssertEqual(goals.chests.map(\.id), [ProgressRules.welcomeChestId])

        // The same Tier II crossed today is news: one moment and its chest.
        let (d2, _) = try freshDefaults()
        let goals2 = NoopGoalsStore(defaults: d2, replaced: { false })
        let fresh = NoopProgressStore(defaults: d2, goals: goals2, replaced: { false })
        fresh.settle(trophies: [], wear: nil, timeKeys: [], training: nil, now: day(399))
        let today = TrophyEngine.evaluate(["show-up": (251..<401).map { TrophyEvent(date: day($0)) }], calendar: cal)
        fresh.settle(trophies: today, wear: nil, timeKeys: [], training: nil, now: day(400))
        XCTAssertEqual(fresh.moments.map(\.awards), [["show-up.2"]])
        XCTAssertEqual(goals2.chests.first { $0.id == "tr-show-up.2" }?.tier, .rare)
        XCTAssertTrue(fresh.moments.allSatisfy { $0.chest != nil })
    }

    @MainActor func testNothingIsWrittenOnceARestoreHasLanded() throws {
        let (d, name) = try freshDefaults()
        let store = NoopProgressStore(defaults: d, goals: NoopGoalsStore(defaults: d, replaced: { true }), replaced: { true })
        store.settle(trophies: history().trophies, wear: history().wear, timeKeys: [], training: nil)
        XCTAssertNil(d.persistentDomain(forName: name)?[NoopProgressStore.trophiesKey])
    }

    /// A run longer than the strap's read span (400 days) keeps counting: its seed is saved and read back.
    @MainActor func testTheWearRunIsKeptPastTheReadSpan() throws {
        let (d, _) = try freshDefaults()
        let cal = Calendar(identifier: .gregorian)
        let worn = (0..<800).map { WearDayStreak.WeekDay(date: day($0), day: .worn) }
        var seed: WearRun.Seed?
        for i in stride(from: 399, to: 800, by: 20) {
            let store = NoopProgressStore(defaults: d, goals: NoopGoalsStore(defaults: d, replaced: { false }), replaced: { false })
            let reading = WearRun.reading(Array(worn[(i - 399)...i]), freezes: [], seed: store.wearSeed,
                                          seedBefore: NoopProgressStore.seedBefore(day(i), cal), calendar: cal)
            store.settle(trophies: [], wear: reading, timeKeys: [], training: nil, now: day(i))
            seed = store.wearSeed
        }
        XCTAssertEqual(try XCTUnwrap(seed).run, 769, "the run a month before the last reading (day 799)")
        let last = NoopProgressStore(defaults: d, goals: NoopGoalsStore(defaults: d, replaced: { false }), replaced: { false })
        let reading = WearRun.reading(Array(worn[400...799]), freezes: [], seed: last.wearSeed, calendar: cal)
        XCTAssertEqual(reading.current, 800)
        XCTAssertEqual(reading.best, 800)
    }

    /// Freezes won from chests hold the wear streak (U-D1), and the training streak no longer spends them.
    @MainActor func testChestFreezesHoldTheWearStreakNotTheTrainingOne() throws {
        let (d, _) = try freshDefaults()
        let record: [String: Any] = [
            "goals": [], "restPerWeek": 0, "pauses": [], "goalsOn": true, "streaksOn": true,
            "freezeBank": [day(0).timeIntervalSinceReferenceDate, day(0).timeIntervalSinceReferenceDate],
            "startDay": day(0).timeIntervalSinceReferenceDate,
        ]
        d.set(try JSONSerialization.data(withJSONObject: record), forKey: "noop.goals.v1")
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        XCTAssertEqual(goals.freezesHeld, 2)

        let cal = Calendar(identifier: .gregorian)
        let worn = "wwwmww".enumerated().map { i, c in WearDayStreak.WeekDay(date: day(i), day: c == "w" ? .worn : .missed) }
        let wear = WearRun.reading(worn, freezes: goals.freezeBank, calendar: cal)
        XCTAssertEqual(wear.current, 5, "the freeze held the day the band was off")
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        store.settle(trophies: [], wear: wear, timeKeys: [], training: nil)
        XCTAssertEqual(goals.freezesHeld, 1)

        // Past the month's own freeze, a missed training day is missed, whatever the bank holds.
        let training = ActivityStreak.reading(.init(trained: Set([0, 2, 4].map(day)), restPerWeek: 0, freezesPerMonth: 1),
                                              today: day(4).addingTimeInterval(15 * 3_600), calendar: cal)
        XCTAssertEqual(training.day(day(3), calendar: cal), .missed)
    }

    // MARK: Backup

    @MainActor func testTheNewKeysRideTheBackup() throws {
        let (source, _) = try freshDefaults()
        let store = NoopProgressStore(defaults: source, goals: NoopGoalsStore(defaults: source, replaced: { false }), replaced: { false })
        store.settle(trophies: history().trophies, wear: history().wear, timeKeys: [], training: nil)
        let (restored, _) = try freshDefaults()
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: source)), to: restored)
        for key in [NoopProgressStore.trophiesKey, NoopProgressStore.progressKey] {
            XCTAssertEqual(restored.data(forKey: key), source.data(forKey: key), key)
        }
        // Restored, the history is already in: no second Welcome chest and nothing replays.
        let goals = NoopGoalsStore(defaults: restored, replaced: { false })
        let again = NoopProgressStore(defaults: restored, goals: goals, replaced: { false })
        again.settle(trophies: history().trophies, wear: history().wear, timeKeys: [], training: nil)
        XCTAssertEqual(goals.chests.filter { $0.id == ProgressRules.welcomeChestId }.count, 1, "Only the one that came back")
        XCTAssertTrue(again.moments.isEmpty)
    }

    @MainActor func testAnOlderBuildIgnoresKeysItDoesNotKnow() throws {
        let (source, _) = try freshDefaults()
        source.set(Data([1]), forKey: "noop.trophies.v2")
        source.set(Data([2]), forKey: NoopProgressStore.trophiesKey)
        let (restored, _) = try freshDefaults()
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: source)), to: restored)
        XCTAssertNil(restored.object(forKey: "noop.trophies.v2"))
        XCTAssertEqual(restored.data(forKey: NoopProgressStore.trophiesKey), Data([2]))
    }

    @MainActor func testMergeKeepsAwardsAndSeenMarksFromBothSides() throws {
        let e = JSONEncoder()
        let mine = try e.encode(NoopProgressStore.StoredTrophies(awarded: ["show-up.1": day(5)], seen: ["show-up.1"], backfilled: true))
        let theirs = try e.encode(NoopProgressStore.StoredTrophies(awarded: ["show-up.1": day(3), "green-days.1": day(9)],
                                                                   seen: ["green-days.1"], backfilled: false))
        let m = try JSONDecoder().decode(NoopProgressStore.StoredTrophies.self,
                                         from: XCTUnwrap(NoopProgressStore.mergedTrophies(phone: mine, backup: theirs)))
        XCTAssertEqual(m.awarded, ["show-up.1": day(3), "green-days.1": day(9)])
        XCTAssertEqual(m.seen, ["green-days.1", "show-up.1"])
        XCTAssertTrue(m.backfilled)

        let p1 = try e.encode(NoopProgressStore.StoredProgress(rungs: [7: day(6)], rungsSeen: [7], welcomeGiven: true, trainingBest: 12))
        let p2 = try e.encode(NoopProgressStore.StoredProgress(rungs: [30: day(29)], rungsSeen: [], welcomeGiven: false, trainingBest: 41))
        let p = try JSONDecoder().decode(NoopProgressStore.StoredProgress.self,
                                         from: XCTUnwrap(NoopProgressStore.mergedProgress(phone: p1, backup: p2)))
        XCTAssertEqual(p.rungs, [7: day(6), 30: day(29)])
        XCTAssertTrue(p.welcomeGiven)
        XCTAssertEqual(p.trainingBest, 41)

        // The newer wear seed wins; an older record without one still decodes.
        let old = WearRun.Seed(day: day(10), run: 10, best: 10, bestDay: day(10), spent: 0)
        let new = WearRun.Seed(day: day(40), run: 40, best: 40, bestDay: day(40), spent: 1)
        let s1 = try e.encode(NoopProgressStore.StoredProgress(wearSeed: old))
        let s2 = try e.encode(NoopProgressStore.StoredProgress(wearSeed: new))
        let s = try JSONDecoder().decode(NoopProgressStore.StoredProgress.self,
                                         from: XCTUnwrap(NoopProgressStore.mergedProgress(phone: s1, backup: s2)))
        XCTAssertEqual(s.wearSeed, new)
        let legacy = Data(#"{"v":1,"rungs":{},"rungsSeen":[],"welcomeGiven":true}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(NoopProgressStore.StoredProgress.self, from: legacy).wearSeed)
    }

    // MARK: The level

    @MainActor func testTheLevelStartsAtItsBorders() {
        for (days, level) in [(0, 1), (29, 1), (30, 2), (61, 2), (62, 3), (295, 8), (296, 9)] {
            XCTAssertEqual(WearLevel(days: days).level, level, "\(days) days")
        }
        XCTAssertEqual(WearLevel(days: 0).daysToNext, 30)
        XCTAssertEqual(WearLevel(days: 40).done, 10)
        XCTAssertEqual(WearLevel(days: 40).needed, 32)
    }

    @MainActor func testWornDaysCountOnceAndAreJoinedByAMerge() throws {
        let (d, _) = try freshDefaults()
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        XCTAssertEqual(store.level.level, 1)
        store.noteWorn([20261201, 20261202])
        store.noteWorn([20261202, 20261203])
        store.settle(trophies: [], wear: nil, timeKeys: [], training: nil, now: day(1))
        let again = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        XCTAssertEqual(again.level.days, 3)
        again.settle(trophies: [], wear: nil, timeKeys: [], training: nil, now: day(400))
        XCTAssertEqual(again.level.days, 3, "an empty reading takes no day away")

        let theirs = try JSONEncoder().encode(NoopProgressStore.StoredProgress(wornDays: [20261130, 20261203], wornFilled: true))
        let joined = try JSONDecoder().decode(NoopProgressStore.StoredProgress.self, from: XCTUnwrap(
            NoopProgressStore.mergedProgress(phone: d.data(forKey: NoopProgressStore.progressKey), backup: theirs)))
        XCTAssertEqual(joined.wornDays, [20261130, 20261201, 20261202, 20261203])
        XCTAssertNil(joined.wornFilled, "the days the merge brought are counted")
    }

    @MainActor func testOnlyDaysWornForGoodCount() {
        func read(_ plan: [WearDayStreak.Day], edge: Date? = nil) -> Int {
            WearLevel.worn(in: plan.enumerated().map { .init(date: day($0.offset), day: $0.element) }, edge: edge).count
        }
        XCTAssertEqual(read([.worn, .missed, .worn, .worn, .pending]), 3)
        XCTAssertEqual(read([.worn, .worn], edge: day(0)), 1, "the run may have begun before the days read")
        XCTAssertEqual(read([.missed, .pending, .worn]), 0, "a little wear today counts only if yesterday stays unworn")
        XCTAssertEqual(read([.worn, .pending, .worn]), 2)
    }

    // MARK: The wear streak switch

    @MainActor func testHidingTheWearStreakKeepsWhatItCountedAndWon() throws {
        let (d, _) = try freshDefaults()
        let cal = Calendar(identifier: .gregorian)
        func run(_ n: Int) -> WearRun.Reading {
            WearRun.reading((0..<n).map { WearDayStreak.WeekDay(date: day($0), day: .worn) }, freezes: [], calendar: cal)
        }
        let goals = NoopGoalsStore(defaults: d, replaced: { false })
        let store = NoopProgressStore(defaults: d, goals: goals, replaced: { false })
        XCTAssertTrue(goals.wearStreakOn, "on until the wearer hides it")
        store.settle(trophies: [], wear: run(5), timeKeys: [], training: nil, now: day(5))
        store.settle(trophies: [], wear: run(7), timeKeys: [], training: nil, now: day(7))
        XCTAssertTrue(goals.unopened.contains { $0.id == "sr-7" })

        store.setWearStreak(false)
        XCTAssertNil(store.wear)
        XCTAssertEqual(store.streakDays, 0)
        XCTAssertNil(store.nextChest)
        XCTAssertFalse(goals.unopened.contains { $0.id == "sr-7" })
        XCTAssertTrue(store.moments.allSatisfy { $0.rung == nil })
        // It is still counted while hidden.
        store.settle(trophies: [], wear: run(30), timeKeys: [], training: nil, now: day(30))
        XCTAssertEqual(store.wearRun?.current, 30)

        // Kept over a launch, with every chest there once it is shown again.
        let goalsAgain = NoopGoalsStore(defaults: d, replaced: { false })
        XCTAssertFalse(goalsAgain.wearStreakOn)
        let again = NoopProgressStore(defaults: d, goals: goalsAgain, replaced: { false })
        again.setWearStreak(true)
        XCTAssertEqual(Set(goalsAgain.unopened.map(\.id)).intersection(["sr-7", "sr-30"]), ["sr-7", "sr-30"])
        XCTAssertFalse(again.moments.contains { $0.rung == 30 }, "a rung reached while hidden is not played later")
    }

    @MainActor func testTheStreakSwitchSurvivesAMergeAndAnOldRecord() throws {
        let (mine, _) = try freshDefaults(), (theirs, _) = try freshDefaults()
        let hidden = NoopGoalsStore(defaults: theirs, replaced: { false })
        hidden.setWearStreak(false)
        _ = NoopGoalsStore(defaults: mine, replaced: { false })
        let backup = try XCTUnwrap(theirs.data(forKey: NoopGoalsStore.storageKey))
        let phone = try XCTUnwrap(mine.data(forKey: NoopGoalsStore.storageKey))
        mine.set(NoopGoalsStore.merged(phone: phone, backup: backup), forKey: NoopGoalsStore.storageKey)
        XCTAssertFalse(NoopGoalsStore(defaults: mine, replaced: { false }).wearStreakOn, "never chosen here: the backup's choice")
        // A choice made on this phone wins.
        let chosen = NoopGoalsStore(defaults: mine, replaced: { false })
        chosen.setWearStreak(true)
        let now = try XCTUnwrap(mine.data(forKey: NoopGoalsStore.storageKey))
        mine.set(NoopGoalsStore.merged(phone: now, backup: backup), forKey: NoopGoalsStore.storageKey)
        XCTAssertTrue(NoopGoalsStore(defaults: mine, replaced: { false }).wearStreakOn)

        let (old, _) = try freshDefaults()
        try optedIn(old)
        XCTAssertTrue(NoopGoalsStore(defaults: old, replaced: { false }).wearStreakOn)
    }
}
