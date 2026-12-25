import XCTest
@testable import StrandFitness

final class LookChallengeTests: XCTestCase {
    private typealias LC = LookChallenge

    private let utc = TimeZone(identifier: "UTC")!
    private let athens = TimeZone(identifier: "Europe/Athens")!
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    private func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        c.firstWeekday = 2
        return c
    }

    /// Day 0 is Monday 2026-10-05. The challenges start on day 70, a Monday, at 08:00.
    private func at(_ day: Int, _ hour: Double = 18, _ zone: TimeZone? = nil) -> Date {
        let cal = calendar(zone ?? utc)
        let d = cal.date(byAdding: .day, value: day, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
        return cal.date(bySettingHour: Int(hour), minute: Int((hour * 60).truncatingRemainder(dividingBy: 60)), second: 0, of: d)!
    }

    private let start = 70

    private func session(_ day: Int, _ hour: Double = 18, min: Double = 45, sport: String = "Running", km: Double = 0,
                         confirmed: Bool = true, gentle: Bool = false, zone: TimeZone? = nil) -> LC.Session {
        LC.Session(PeriodGoal.Session(start: at(day, hour, zone), durationS: min * 60, distanceM: km * 1000, climbM: 0, sport: sport),
                   confirmed: confirmed, gentle: gentle, zone: zone)
    }

    private func night(_ day: Int, hours: Double = 7.5, onset: Double = 23) -> LC.Night {
        LC.Night(.init(onset: at(day, onset), asleepMin: hours * 60))
    }

    private func morning(_ day: Int, _ recovery: Double, low: Bool = false) -> LC.Morning {
        LC.Morning(at: at(day, 7), recovery: recovery, isLow: low)
    }

    /// Sessions on the first `perWeek` days of each of the ten weeks before the start.
    private func history(_ perWeek: Int) -> [LC.Session] { (0..<start).filter { $0 % 7 < perWeek }.map { session($0) } }

    private func look(_ id: String, _ rarity: RewardChest.Tier = .common) -> PremiumLook {
        PremiumLook(id: id, kind: .landscape, rarity: rarity)
    }

    private func pick(_ look: PremiumLook, _ path: LC.Path = .active, in state: LC.State = .init(),
                      _ evidence: LC.Evidence = .init(), at now: Date? = nil, zone: TimeZone? = nil) -> LC.State {
        LC.pick(look, path: path, in: state, evidence: evidence, now: now ?? at(start, 8), calendar: calendar(zone ?? utc))
    }

    private func win(_ at: Date, _ days: [Int] = []) -> LC.Win {
        LC.Win(at: at, days: days.map { LC.civilDay(self.at($0), utc) })
    }

    private func read(_ state: LC.State, _ sessions: [LC.Session], now: Date) -> LC.Reading {
        LC.reading(state, evidence: .init(sessions: sessions), now: now)
    }

    private func counted(_ state: LC.State, _ sessions: [LC.Session], day: Int = 200) -> Int? {
        read(state, sessions, now: at(day)).looks.first?.counted
    }

    // MARK: Effort

    func testEffortByRarityAndUsualWeek() {
        let want: [(perWeek: Int, days: [Int], ceiling: Int)] =
            [(1, [3, 5, 10, 15], 3), (3, [8, 15, 29, 44], 4), (6, [10, 20, 40, 60], 5)]
        for (perWeek, days, ceiling) in want {
            let plans = RewardChest.Tier.allCases.map {
                LC.plan(.active, rarity: $0, evidence: .init(sessions: history(perWeek)), now: at(start, 8), calendar: calendar(utc))
            }
            XCTAssertEqual(plans.map(\.days), days, "\(perWeek) a week")
            XCTAssertEqual(Set(plans.map(\.perWeek)), [ceiling])
        }
    }

    /// The calendar weeks to win by keeping the usual week, as the report states them.
    func testWeeksToWinAtTheUsualPace() {
        for (perWeek, weeks) in [(1, [3, 5, 10, 15]), (3, [3, 5, 10, 15]), (6, [2, 4, 8, 12])] {
            for tier in RewardChest.Tier.allCases {
                let past = history(perWeek)
                let state = pick(look("a", tier), .active, .init(sessions: past))
                let after = (start..<start + 140).filter { $0 % 7 < perWeek }.map { session($0) }
                let won = read(state, past + after, now: at(start + 140)).state.wins["a"]!.at
                XCTAssertEqual(Int(won.timeIntervalSince(at(start, 0)) / (7 * 86_400)) + 1, weeks[tier.rawValue], "\(perWeek) a week, \(tier)")
            }
        }
    }

    func testNoHistoryGetsTheGentleStart() {
        for path in LC.Path.allCases {
            let plan = LC.plan(path, rarity: .common, evidence: .init(), now: at(start), calendar: calendar(utc))
            XCTAssertEqual(plan.days, 5)
            XCTAssertEqual(plan.perWeek, 3)
        }
        // Two weeks are too few to call usual.
        let two = LC.Evidence(sessions: (56..<70).map { session($0) })
        XCTAssertEqual(LC.plan(.active, rarity: .common, evidence: two, now: at(start), calendar: calendar(utc)).days, 5)
    }

    func testAWearerWhoStoppedTrainingIsAskedForTheLeast() {
        let old = LC.Evidence(sessions: (0..<14).map { session($0) })
        XCTAssertEqual(LC.plan(.active, rarity: .common, evidence: old, now: at(start, 8), calendar: calendar(utc)).days, 3)
    }

    // MARK: Fair for every sport

    func testEverySportFinishesAtTheSameTime() {
        let sports: [(sport: String, min: Double, km: Double)] =
            [("Swimming", 40, 1.5), ("Running", 30, 6), ("Basketball", 90, 0), ("Strength", 60, 0)]
        func wins(_ sport: (sport: String, min: Double, km: Double)) -> Date? {
            // The same hour of finishing, so only the sport differs.
            func one(_ d: Int) -> LC.Session { session(d, 19 - sport.min / 60, min: sport.min, sport: sport.sport, km: sport.km) }
            let past = (0..<start).filter { [0, 2, 4].contains($0 % 7) }.map(one)
            let state = pick(look("a", .rare), .active, .init(sessions: past))
            let after = (start..<start + 70).filter { [0, 2, 4].contains($0 % 7) }.map(one)
            return read(state, past + after, now: at(start + 70)).state.wins["a"]?.at
        }
        let dates = sports.map(wins)
        XCTAssertNotNil(dates[0])
        XCTAssertEqual(Set(dates).count, 1)
    }

    func testSportsMix() {
        let mixed = [session(70, sport: "Swimming"), session(71, sport: "Strength"), session(72, sport: "Climbing")]
        XCTAssertEqual(counted(pick(look("a")), mixed), 3)
    }

    // MARK: What counts

    func testOlderActivityNeverCounts() {
        let state = pick(look("a"))
        XCTAssertEqual(counted(state, [session(69), session(70, 7)]), 0)
        XCTAssertEqual(counted(state, [session(69), session(70, 9)]), 1)
        // Begun before the pick, ended after it.
        XCTAssertEqual(counted(state, [session(70, 7.75)]), 0)
    }

    func testActiveDayNeedsTwentyMinutes() {
        let state = pick(look("a"))
        XCTAssertEqual(counted(state, [session(70, min: 19)]), 0)
        XCTAssertEqual(counted(state, [session(70, min: 20)]), 1)
        XCTAssertEqual(counted(state, [session(70, 9, min: 10), session(70, 18, min: 10)]), 1)
    }

    func testTwoSessionsInOneDayAreOneDay() {
        XCTAssertEqual(counted(pick(look("a")), [session(70, 9), session(70, 18)]), 1)
    }

    func testDuplicateWorkoutsCountOnce() {
        let state = pick(look("a"))
        XCTAssertEqual(counted(state, [session(70), session(70)]), 1)
        // Two copies of a 12-minute workout, one a few minutes late, are not 24 minutes.
        XCTAssertEqual(counted(state, [session(70, 18, min: 12), session(70, 18.05, min: 12)]), 0)
    }

    func testUnconfirmedAndUnfinishedWorkoutsDoNotCount() {
        let state = pick(look("a"))
        XCTAssertEqual(counted(state, [session(70, confirmed: false)]), 0)
        XCTAssertEqual(read(state, [session(70, 18)], now: at(70, 18.5)).looks[0].counted, 0)
        XCTAssertEqual(read(state, [session(70, 18)], now: at(70, 19)).looks[0].counted, 1)
        // Nor do they set the usual week.
        let detected = (0..<start).map { session($0, confirmed: false) }
        XCTAssertEqual(LC.plan(.active, rarity: .common, evidence: .init(sessions: detected), now: at(start), calendar: calendar(utc)).days, 5)
    }

    func testCorrectedAndDeletedWorkouts() {
        let state = pick(look("a"))
        XCTAssertEqual(counted(state, [session(70), session(71)]), 2)
        XCTAssertEqual(counted(state, [session(70), session(71, min: 5)]), 1)
        XCTAssertEqual(counted(state, [session(70)]), 1)
    }

    func testAWonLookStaysWonAndTakesNoLaterDays() {
        let five = [70, 71, 72, 77, 78].map { session($0) }
        let won = read(pick(look("a")), five, now: at(80)).state
        XCTAssertEqual(won.wins["a"], win(at(78, 18.75), [70, 71, 72, 77, 78]))
        // Everything behind the win is deleted.
        let after = read(won, [session(85)], now: at(90))
        XCTAssertEqual(after.state, won)
        XCTAssertTrue(after.looks.isEmpty)
        XCTAssertEqual(after.countedThisWeek, 0)
        XCTAssertEqual(pick(look("a"), in: won, at: at(90)), won)
    }

    // MARK: No pressure, no overtraining

    func testAGapTakesNothingAway() {
        let state = pick(look("a", .rare))
        XCTAssertEqual(counted(state, [session(70), session(71)], day: 72), 2)
        XCTAssertEqual(counted(state, [session(70), session(71)], day: 400), 2)
        XCTAssertEqual(counted(state, [session(70), session(71), session(399)], day: 400), 3)
    }

    func testTheWeekHasACeiling() {
        let past = history(6)
        let state = pick(look("a", .rare), .active, .init(sessions: past))
        let r = read(state, past + (70..<77).map { session($0) }, now: at(76, 23))
        XCTAssertEqual(r.looks[0].counted, 5)
        XCTAssertEqual(r.countedThisWeek, 5)
        // Monday opens a new week.
        XCTAssertEqual(read(state, past + (70..<78).map { session($0) }, now: at(77, 23)).looks[0].counted, 6)
    }

    func testSwitchingLooksDoesNotGetRoundTheCeilingOrTheDay() {
        var state = pick(look("a", .rare))
        state = pick(look("b", .rare), in: state, at: at(72, 12))
        // The morning of day 72 went to a, so its evening is not a day for b; 3 is the week's ceiling here.
        let r = read(state, [session(70), session(72, 9), session(72, 18), session(73), session(74)], now: at(76))
        XCTAssertEqual(r.looks.map(\.look), ["b", "a"])
        XCTAssertEqual(r.looks.map(\.counted), [1, 2])
        XCTAssertEqual(r.countedThisWeek, 3)
    }

    // MARK: Sleep and recovery

    func testSleepPath() {
        let past = (0..<start).map { night($0, hours: $0 % 7 < 3 ? 7.5 : 6) }
        let plan = LC.plan(.sleep, rarity: .common, evidence: .init(nights: past), now: at(start, 8), calendar: calendar(utc))
        XCTAssertEqual(plan, LC.Plan(days: 8, perWeek: 4, bar: 420))

        let state = pick(look("a"), .sleep, .init(nights: past))
        // A full night, a nap the same day, a short night, one begun after midnight (still day 72's).
        let nights = [night(70), night(71, hours: 1, onset: 14), night(71, hours: 5), night(73, hours: 7, onset: 1)]
        let r = LC.reading(state, evidence: .init(nights: past + nights), now: at(80))
        XCTAssertEqual(r.looks[0].counted, 2)
        XCTAssertEqual(r.looks[0].remaining, 6)
    }

    func testAShortSleeperIsAskedForTheirOwnGoodNight() {
        let past = (0..<start).map { night($0, hours: $0 % 2 == 0 ? 6 : 5.5) }
        let plan = LC.plan(.sleep, rarity: .common, evidence: .init(nights: past), now: at(start, 8), calendar: calendar(utc))
        XCTAssertEqual(plan.bar, 360)
    }

    func testRecoveryPathCountsRestOnALowMorning() {
        let state = pick(look("a"), .recovery, at: at(69, 20))
        func counted(_ sessions: [LC.Session], now: Date) -> Int {
            LC.reading(state, evidence: .init(sessions: sessions, mornings: [morning(70, 20, low: true)]), now: now).looks[0].counted
        }
        // Known only when the day is over, so it is never given and taken back.
        XCTAssertEqual(counted([], now: at(70, 23)), 0)
        XCTAssertEqual(counted([], now: at(71, 0)), 1)
        XCTAssertEqual(counted([session(70)], now: at(71)), 0)
        XCTAssertEqual(counted([session(70, sport: "Walking", gentle: true)], now: at(71)), 1)
    }

    func testRecoveryPathCountsARecoveredMorning() {
        let past = (0..<start).map { morning($0, [50, 55, 60][$0 % 3]) }
        let state = pick(look("a"), .recovery, .init(mornings: past))
        XCTAssertEqual(state.picks[0].plan.bar, 55)
        let r = LC.reading(state, evidence: .init(sessions: [session(71)], mornings: past + [morning(71, 58), morning(72, 52)]), now: at(80))
        XCTAssertEqual(r.looks[0].counted, 1)
    }

    /// An athlete whose usual is above green is not asked to beat it.
    func testTheRecoveryBarStopsAtGreen() {
        let past = (0..<start).map { morning($0, 85) }
        XCTAssertEqual(LC.plan(.recovery, rarity: .common, evidence: .init(mornings: past), now: at(start), calendar: calendar(utc)).bar, 67)
    }

    func testChangingThePathKeepsTheShareDone() {
        let past = history(3)
        var state = pick(look("a"), .active, .init(sessions: past))
        state = pick(look("a"), .sleep, in: state, at: at(77, 8))
        // 4 of 8 active days, then injured: half of the 5 good nights are left, rounded up.
        let sessions = past + [70, 71, 72, 73].map { session($0) }
        let half = LC.reading(state, evidence: .init(sessions: sessions), now: at(77))
        XCTAssertEqual(half.looks[0].fraction, 0.5)
        XCTAssertEqual(half.looks[0].remaining, 3)
        let won = LC.reading(state, evidence: .init(sessions: sessions, nights: [77, 78, 79].map { night($0) }), now: at(90))
        XCTAssertEqual(won.state.wins["a"]?.at, at(80, 6.5))
    }

    // MARK: Pause and resume

    func testPauseAndResume() {
        var state = pick(look("a"), .active, .init(sessions: history(3)))
        state = pick(look("b"), in: state, at: at(77, 8))
        state = pick(look("a"), in: state, at: at(84, 8))
        let sessions = [session(70), session(71), session(77), session(84)]
        let r = read(state, sessions, now: at(90))
        XCTAssertEqual(r.looks.map(\.look), ["a", "b"])
        XCTAssertEqual(r.looks.map(\.counted), [3, 1])
        XCTAssertEqual(r.looks.map(\.isActive), [true, false])
        // The plan is the one it began with, though the usual week has changed.
        XCTAssertEqual(state.picks[2].plan, state.picks[0].plan)
        XCTAssertEqual(r.looks[0].remaining, 5)
    }

    func testPickingTheActiveLookAgainChangesNothing() {
        let state = pick(look("a"))
        XCTAssertEqual(pick(look("a"), in: state, at: at(75)), state)
    }

    // MARK: Late sync

    func testLateSyncCountsWhereItHappened() {
        var state = pick(look("a"))
        state = pick(look("b"), in: state, at: at(79, 8))
        let four = [70, 71, 72, 77].map { session($0) }
        XCTAssertTrue(read(state, four, now: at(80)).state.wins.isEmpty)
        // Day 78 arrives days later: it finishes the paused look, dated when it happened.
        let late = read(state, four + [session(78)], now: at(95))
        XCTAssertEqual(late.state.wins, ["a": win(at(78, 18.75), [70, 71, 72, 77, 78])])
        XCTAssertEqual(late.looks.map(\.look), ["b"])
        // One from before the pick still counts for nothing.
        XCTAssertTrue(read(state, four + [session(69)], now: at(95)).state.wins.isEmpty)
    }

    func testOrderOfEvidenceDoesNotMatter() {
        let state = pick(look("a", .rare))
        let sessions = (70..<90).flatMap { [session($0, 9, min: 15), session($0, 18, min: 15)] }
        XCTAssertEqual(read(state, sessions, now: at(95)), read(state, sessions.reversed(), now: at(95)))
    }

    func testEvidenceFromReachesBackToTheOldestOpenPick() {
        var state = pick(look("a"))
        XCTAssertNil(LC.State().evidenceFrom)
        state = pick(look("b"), in: state, at: at(80, 8))
        XCTAssertEqual(state.evidenceFrom, at(69, 8))
        state.wins["a"] = win(at(79))
        XCTAssertEqual(state.evidenceFrom, at(79, 8))
    }

    // MARK: Time zones and clocks

    func testTravelKeepsDaysWhereTheyHappened() {
        let state = pick(look("a"), at: at(70, 8, athens), zone: athens)
        // 20:00 in New York is already the next day in Athens: with the 09:00 run there it is still one day.
        let inNewYork = [session(71, 9, zone: newYork), session(71, 20, zone: newYork)]
        XCTAssertEqual(counted(state, inNewYork), 1)
        // Two evenings in a row across the flight to Tokyo are two days.
        XCTAssertEqual(counted(state, [session(72, 20, zone: newYork), session(74, 7, zone: tokyo)]), 2)
    }

    func testEvidenceWithoutAZoneUsesThePlaceOfThePick() {
        let state = pick(look("a"), at: at(70, 8, newYork), zone: newYork)
        // 09:00 and 21:00 on one New York day are two dates in UTC.
        let day = [9.0, 21].map { hour in
            LC.Session(PeriodGoal.Session(start: at(71, hour, newYork), durationS: 1800, distanceM: 0, climbM: 0, sport: "Rowing"), confirmed: true)
        }
        XCTAssertEqual(counted(state, day), 1)
    }

    /// Europe's clocks go back on Sunday 25 October 2026 (day 20) and forward on 28 March 2027 (day 174).
    func testClockChanges() {
        for sunday in [20, 174] {
            let state = pick(look("a", .rare), at: at(sunday - 2, 8, athens), zone: athens)
            let each = (sunday - 1...sunday + 1).flatMap { [session($0, 0.5, zone: athens), session($0, 23, zone: athens)] }
            XCTAssertEqual(read(state, each, now: at(sunday + 3)).looks[0].counted, 3)
            let dayEnds = LC.pick(look("r"), path: .recovery, in: .init(), evidence: .init(), now: at(sunday - 1, 8, athens), calendar: calendar(athens))
            let low = LC.Morning(at: at(sunday, 7, athens), recovery: 20, isLow: true, zone: athens)
            for (now, days) in [(at(sunday, 23, athens), 0), (at(sunday + 1, 0, athens), 1)] {
                XCTAssertEqual(LC.reading(dayEnds, evidence: .init(mornings: [low]), now: now).looks[0].counted, days)
            }
        }
    }

    func testAPickMadeWithTheClockAheadDoesNotComeBack() {
        let ahead = pick(look("a"), at: at(300))
        XCTAssertTrue(read(ahead, [session(70)], now: at(71)).looks.isEmpty)
        let fixed = pick(look("b"), in: ahead)
        XCTAssertEqual(fixed.picks.map(\.look), ["b"])
    }

    func testWeeksBeginOnMonday() {
        XCTAssertEqual(LC.week(LC.civilDay(at(69), utc)) + 1, LC.week(LC.civilDay(at(70), utc)))
        XCTAssertEqual(LC.week(LC.civilDay(at(70), utc)), LC.week(LC.civilDay(at(76), utc)))
    }

    // MARK: Merge

    func testMergeKeepsEveryWinAndCountsADayOnce() {
        let sessions = [70, 71, 72, 77, 78, 84].map { session($0) }
        // One phone won a; the other had b active for the same days, not read yet, and won c earlier.
        let phone = read(pick(look("a")), sessions, now: at(90)).state
        var backup = pick(look("b"), at: at(70, 9))
        backup.wins["c"] = win(at(50), [50])
        XCTAssertNotNil(phone.wins["a"])

        let both = LC.merged(phone, backup)
        XCTAssertEqual(Set(both.wins.keys), ["a", "c"])
        // The five days that paid for a are spent; only day 84 is left for b.
        let r = read(both, sessions, now: at(90))
        XCTAssertEqual(r.state.wins, both.wins)
        XCTAssertEqual(r.looks.map(\.counted), [1])
    }

    /// Days a win took still fill their week, so a merge does not lift the ceiling.
    func testDaysSpentOnAWinFillTheirWeek() {
        var state = pick(look("b", .rare))
        state.wins["a"] = win(at(72), [70, 71])
        XCTAssertEqual(counted(state, (70..<77).map { session($0) }), 1)
    }

    func testMergeOfTheSameLookCountsADayOnce() {
        let sessions = [70, 71].map { session($0) }
        let both = LC.merged(pick(look("a", .rare)), pick(look("a", .rare), at: at(70, 9)))
        XCTAssertEqual(counted(both, sessions + sessions), 2)
    }

    func testMergeNeverAsksForMoreAndKeepsTheEarlierWin() {
        var hard = pick(look("a"), .active, .init(sessions: history(6)))
        var easy = pick(look("a"), .active, .init(sessions: history(1)), at: at(71, 8))
        XCTAssertEqual(counted(LC.merged(hard, easy), [session(70)]), 1)
        XCTAssertEqual(read(LC.merged(hard, easy), [], now: at(80)).looks[0].remaining, 3)
        hard.wins["x"] = win(at(10), [9, 10])
        easy.wins["x"] = win(at(5), [4, 9])
        XCTAssertEqual(LC.merged(hard, easy).wins["x"], win(at(5), [4, 9, 10]))
    }

    func testMergeIsTheSameInAnyOrder() {
        var a = pick(look("a"))
        a = pick(look("b"), in: a, at: at(75))
        var b = pick(look("b"), .sleep)
        a.wins["z"] = win(at(4), [2, 4])
        b.wins["z"] = win(at(3), [1, 3])
        var c = pick(look("a"), .active, .init(sessions: history(6)))
        c.wins["z"] = win(at(6), [3, 6])
        XCTAssertEqual(LC.merged(a, b), LC.merged(b, a))
        XCTAssertEqual(LC.merged(a, c), LC.merged(c, a))
        XCTAssertEqual(LC.merged(LC.merged(a, b), c), LC.merged(a, LC.merged(b, c)))
        XCTAssertEqual(LC.merged(a, a), a)
    }

    // MARK: Saving

    func testStateAndCatalogRoundTrip() throws {
        var state = pick(look("a"), at: at(70, 8).addingTimeInterval(0.123_456), zone: tokyo)
        state.wins["b"] = win(at(12), [11, 12])
        XCTAssertEqual(try JSONDecoder().decode(LC.State.self, from: JSONEncoder().encode(state)), state)

        let json = #"[{"id":"land-a","kind":"landscape","rarity":2,"set":"north"},{"id":"orb-b","kind":"orb","rarity":0}]"#
        XCTAssertEqual(try JSONDecoder().decode([PremiumLook].self, from: Data(json.utf8)),
                       [PremiumLook(id: "land-a", kind: .landscape, rarity: .epic, set: "north"), PremiumLook(id: "orb-b", kind: .orb, rarity: .common)])
    }
}
