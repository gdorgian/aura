import XCTest
@testable import StrandFitness

final class TrophyTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    /// 2026-10-05 is a Monday.
    private func day(_ n: Int, hour: Int = 9) -> Date {
        cal.date(byAdding: .hour, value: n * 24 + hour, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    private func trophy(_ id: String) -> Trophy { TrophyCatalog.named(id)! }

    func testCatalogueIdsAreUniqueAndThresholdsAscend() {
        XCTAssertEqual(Set(TrophyCatalog.all.map(\.id)).count, TrophyCatalog.all.count)
        for t in TrophyCatalog.all {
            XCTAssertEqual(t.thresholds, t.thresholds.sorted(), t.id)
            XCTAssertTrue(t.thresholds.count == 5 || t.thresholds.count == 1, t.id)
        }
    }

    func testCostlyThresholdsFromThePlan() {
        XCTAssertEqual(trophy("show-up").thresholds, [12, 150, 500, 1_000, 1_500])
        XCTAssertEqual(trophy("full-nights").thresholds, [15, 150, 500, 1_000, 2_000])
        XCTAssertEqual(trophy("always-on").thresholds, [20, 100, 365, 730, 1_095])
        XCTAssertEqual(trophy("tonnage").thresholds, [50_000, 250_000, 1_000_000, 3_000_000, 6_000_000])
    }

    func testTiersCarryTheDateTheyWereCrossed() {
        let events = (0..<30).map { TrophyEvent(date: day($0)) }
        let p = TrophyEngine.progress(trophy("show-up"), events: events.reversed(), calendar: cal)
        XCTAssertEqual(p.value, 30)
        XCTAssertEqual(p.tier, 1)
        XCTAssertEqual(p.crossed, [day(11)])
        XCTAssertEqual(p.next, 150)
        XCTAssertEqual(p.awards, [ProgressAward(id: "show-up.1", date: day(11))])
    }

    func testProgressKeepsItsFirstCountedDay() {
        let p = TrophyEngine.progress(trophy("show-up"), events: [TrophyEvent(date: day(3)), TrophyEvent(date: day(1))], calendar: cal)
        XCTAssertEqual(p.started, day(1))
        XCTAssertNil(TrophyEngine.progress(trophy("show-up"), events: [], calendar: cal).started)
    }

    func testChaseFollowsThePinUntilItIsMaxedThenTheNearest() {
        let far = TrophyEngine.progress(trophy("show-up"), events: (0..<5).map { TrophyEvent(date: day($0)) }, calendar: cal)
        let near = TrophyEngine.progress(trophy("full-nights"), events: (0..<13).map { TrophyEvent(date: day($0)) }, calendar: cal)
        let first = TrophyEngine.progress(trophy("first-night"), events: [], calendar: cal)
        XCTAssertEqual(TrophyChase.pick([far, near, first], pinned: nil)?.id, "full-nights")
        XCTAssertEqual(TrophyChase.pick([far, near, first], pinned: "show-up")?.id, "show-up")
        let maxed = TrophyEngine.progress(trophy("well-worn"), events: [TrophyEvent(date: day(0))], calendar: cal)
        XCTAssertEqual(TrophyChase.pick([far, maxed], pinned: "well-worn")?.id, "show-up")
        XCTAssertNil(TrophyChase.pick([first], pinned: nil))
    }

    func testOneBigEventCanCrossSeveralTiersAtOnce() {
        let p = TrophyEngine.progress(trophy("tonnage"), events: [TrophyEvent(date: day(0), amount: 300_000)], calendar: cal)
        XCTAssertEqual(p.crossed, [day(0), day(0)])
    }

    func testBigDaysCountAtMostThreeAWeek() {
        // Seven hard days in week one, two in week two.
        let events = (0..<7).map { TrophyEvent(date: day($0)) } + [TrophyEvent(date: day(7)), TrophyEvent(date: day(8))]
        XCTAssertEqual(TrophyEngine.progress(trophy("big-days"), events: events, calendar: cal).value, 5)
    }

    func testNewBestCountsAtMostThreeRecordsASession() {
        let events = (0..<6).map { TrophyEvent(date: day(0, hour: 10 + $0), group: "s1") } + [TrophyEvent(date: day(1), group: "s2")]
        XCTAssertEqual(TrophyEngine.progress(trophy("new-best"), events: events, calendar: cal).value, 4)
    }

    func testOnRecordCountsOneWeighInADay() {
        let events = [TrophyEvent(date: day(0, hour: 7)), TrophyEvent(date: day(0, hour: 20)), TrophyEvent(date: day(1))]
        XCTAssertEqual(TrophyEngine.progress(trophy("on-record"), events: events, calendar: cal).value, 2)
    }

    func testBestMeasureKeepsTheHighest() {
        let events = [TrophyEvent(date: day(0), amount: 40), TrophyEvent(date: day(1), amount: 12)]
        let p = TrophyEngine.progress(trophy("always-on"), events: events, calendar: cal)
        XCTAssertEqual(p.value, 40)
        XCTAssertEqual(p.crossed, [day(0)])
    }

    func testTrophiesWithoutAnyInputAreLeftOut() {
        let p = TrophyEngine.evaluate(["show-up": []], calendar: cal)
        XCTAssertEqual(p.map(\.id), ["show-up"])
        XCTAssertEqual(p[0].tier, 0)
    }

    // MARK: Inputs

    private func days(_ n: Int, recovery: (Int) -> Double? = { _ in 50 }, strain: (Int) -> Double? = { _ in 8 },
                      sleep: (Int) -> Double? = { _ in 400 }) -> [TrophySources.Day] {
        (0..<n).map { TrophySources.Day(date: day($0), recovery: recovery($0), strain: strain($0), sleepMin: sleep($0)) }
    }

    func testAHardDayOnARedMorningDoesNotCount() {
        var s = TrophySources()
        s.days = days(4, recovery: { $0 == 1 ? 20 : 60 }, strain: { _ in 15 })
        XCTAssertEqual(s.events(calendar: cal)["big-days"]?.map(\.date), [day(0), day(2), day(3)])
    }

    func testSevenHoursIsTheLineAndLongerEarnsNothingMore() {
        var s = TrophySources()
        s.days = days(3, sleep: { [419, 420, 600][$0] })
        XCTAssertEqual(s.events(calendar: cal)["full-nights"]?.count, 2)
    }

    func testBounceBackPaysTheRecoveryNotTheCrash() {
        var s = TrophySources()
        // Red, red, green (a bounce), green (not another), red, then green 5 days later (too late).
        s.days = days(11, recovery: { [20, 25, 70, 80, 30, 50, 50, 50, 50, 70, 50][$0] })
        XCTAssertEqual(s.events(calendar: cal)["bounce-back"]?.map(\.date), [day(2)])
    }

    func testClockworkNeedsSixOnsetsWithin45Minutes() {
        var s = TrophySources()
        // Week one: six bedtimes from 23:00 to 23:25 (one past midnight still counts). Week two: hours apart.
        s.sleepOnsets = (0..<6).map { day($0, hour: 23).addingTimeInterval(Double($0) * 300) }
            + (7..<14).map { day($0, hour: 18 + ($0 % 4) * 2) }
        XCTAssertEqual(s.events(calendar: cal)["clockwork"]?.count, 1)
    }

    func testRangeCountsSportsDoneTwice() {
        var s = TrophySources()
        s.sessions = ["Run", "Run", "Swim", "Yoga", "Yoga", "Row"].enumerated().map {
            TrophySources.Session(start: day($0.offset), durationS: 1_800, sport: $0.element, kind: .other, distanceM: nil)
        }
        XCTAssertEqual(s.events(calendar: cal)["range"], [TrophyEvent(date: day(1), amount: 1), TrophyEvent(date: day(4), amount: 2)])
    }

    func testRhythmIsARunOfWeeks() {
        var s = TrophySources()
        // Three sessions in weeks 0, 1 and 3; week 2 has one, so the run breaks.
        let picks = [0, 1, 2, 7, 8, 9, 14, 21, 22, 23]
        s.sessions = picks.map { TrophySources.Session(start: day($0), durationS: 1_800, sport: "Run", kind: .run, distanceM: 5_000) }
        XCTAssertEqual(s.events(calendar: cal)["rhythm"]?.map(\.amount), [1, 2, 1])
    }

    func testOptionalSourcesAreLeftOutUntilTheyHaveSomething() {
        let e = TrophySources().events(calendar: cal)
        XCTAssertNil(e["tonnage"])
        XCTAssertNil(e["lane-lines"])
        XCTAssertNotNil(e["show-up"])
        XCTAssertNotNil(e["first-night"])
    }

    func testFirstsAndDialledIn() {
        var s = TrophySources()
        s.sleepOnsets = (0..<14).map { day($0, hour: 23) }
        let p = TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal)
        XCTAssertEqual(p.first { $0.id == "first-night" }?.crossed, [day(0, hour: 23)])
        XCTAssertEqual(p.first { $0.id == "dialled-in" }?.crossed, [day(13, hour: 23)])
    }

    func testLongHaulAndBalancedWeek() {
        var s = TrophySources()
        s.sessions = [TrophySources.Session(start: day(0), durationS: 3_600, sport: "Run", kind: .run, distanceM: 21_100),
                      TrophySources.Session(start: day(1), durationS: 3_600, sport: "Run", kind: .run, distanceM: 10_000),
                      TrophySources.Session(start: day(2), durationS: 3_600, sport: "Run", kind: .run, distanceM: 10_000)]
        s.days = days(8, recovery: { _ in 60 }, sleep: { $0 == 3 ? 300 : 450 })
        let e = s.events(calendar: cal)
        XCTAssertEqual(e["long-haul"]?.map(\.date), [day(0)])
        XCTAssertEqual(e["balanced-week"]?.map(\.date), [day(6)])
    }
}

final class FitnessTrophyTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + Double(n) * 86_400) }

    private func set(_ n: Int, _ name: String, _ kg: Double, _ reps: Int) -> FitnessStrengthSet {
        FitnessStrengthSet(date: day(n), exerciseId: name, primaryMuscleId: nil, weightKg: kg, reps: reps)
    }

    func testOwnWeightCountsEachStandardOnce() {
        var s = TrophySources()
        s.bodyMassKg = 80
        // Bench 1× by e1RM (70 × 5 ≈ 81.7), the same again, a short squat, then a deadlift at 1.5×.
        s.strengthSets = [set(0, "Bench Press", 70, 5), set(1, "Bench Press", 75, 5), set(2, "Squat", 90, 3),
                          set(3, "Deadlift", 120, 1), set(4, "Dumbbell Bench Press", 90, 5)]
        XCTAssertEqual(s.events(calendar: cal)["own-weight"], [TrophyEvent(date: day(0), amount: 1), TrophyEvent(date: day(3), amount: 2)])
    }

    func testOwnWeightNeedsABodyWeight() {
        var s = TrophySources()
        s.strengthSets = [set(0, "Bench Press", 200, 1)]
        XCTAssertNil(s.events(calendar: cal)["own-weight"])
    }

    func testRoutineRegularFollowsTheMostRunRoutine() {
        var s = TrophySources()
        s.routineSessions = ["A", "B", "A", "A", "B"].enumerated().map { TrophyEvent(date: day($0.offset), group: $0.element) }
        let p = TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal).first { $0.id == "routine-regular" }
        XCTAssertEqual(p?.value, 3)
    }

    func testEngineCountsPointsAboveTheFirstReading() {
        var s = TrophySources()
        s.vo2Max = [42, 41, 43.5, 44.2].enumerated().map { TrophyEvent(date: day($0.offset), amount: $0.element) }
        let p = TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal).first { $0.id == "engine" }
        XCTAssertEqual(p?.value ?? 0, 2.2, accuracy: 1e-9)
        XCTAssertEqual(p?.crossed, [day(2), day(3)])
    }

    func testRepBankCountsAtMost300RepsADay() {
        var s = TrophySources()
        s.tallyReps = [TrophyEvent(date: day(0), amount: 250), TrophyEvent(date: day(0).addingTimeInterval(60), amount: 250),
                       TrophyEvent(date: day(1), amount: 100)]
        let p = TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal).first { $0.id == "rep-bank" }
        XCTAssertEqual(p?.value, 400)
    }

    func testWellWornIsAFirst() {
        var s = TrophySources()
        s.gearPassed = [day(9)]
        let p = TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal).first { $0.id == "well-worn" }
        XCTAssertEqual(p?.crossed, [day(9)])
    }
}
