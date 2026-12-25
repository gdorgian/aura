import XCTest
@testable import StrandFitness

/// The inputs added for the rows that waited on data: zones, routes, water, recorded history and Whole Body.
final class TrophyInputTests: XCTestCase {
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

    private func progress(_ s: TrophySources, _ id: String) -> TrophyProgress? {
        TrophyEngine.evaluate(s.events(calendar: cal), calendar: cal).first { $0.id == id }
    }

    // MARK: Zones

    func testWhoopZoneSharesBecomeMinutes() {
        let z = TrophySources.ZoneMinutes(date: day(0), zonesJSON: #"{"z1":10,"z2":40,"z3":20,"z4":20,"z5":10}"#, durationS: 3_600)
        XCTAssertEqual(z?.easy ?? 0, 24, accuracy: 1e-9)
        XCTAssertEqual(z?.hard ?? 0, 18, accuracy: 1e-9)
        let older = TrophySources.ZoneMinutes(date: day(0), zonesJSON: #"{"zone2":50}"#, durationS: 1_200)
        XCTAssertEqual(older?.easy ?? 0, 10, accuracy: 1e-9)
        XCTAssertNil(TrophySources.ZoneMinutes(date: day(0), zonesJSON: "{}", durationS: 1_200))
        XCTAssertNil(TrophySources.ZoneMinutes(date: day(0), zonesJSON: nil, durationS: 1_200))
    }

    func testTopEndCountsAnHourADayAndNothingOnARedMorning() {
        var s = TrophySources()
        s.days = [TrophySources.Day(date: day(0), recovery: 70, strain: nil, sleepMin: nil),
                  TrophySources.Day(date: day(1), recovery: 20, strain: nil, sleepMin: nil)]
        s.zoneMinutes = [TrophySources.ZoneMinutes(date: day(0), easy: 30, hard: 50),
                         TrophySources.ZoneMinutes(date: day(0, hour: 18), easy: 0, hard: 40),
                         TrophySources.ZoneMinutes(date: day(1), easy: 20, hard: 45)]
        XCTAssertEqual(progress(s, "top-end")?.value, 60)
        XCTAssertEqual(progress(s, "easy-base")?.value, 50)
    }

    func testZoneRowsWaitForZoneData() {
        let e = TrophySources().events(calendar: cal)
        XCTAssertNil(e["top-end"])
        XCTAssertNil(e["easy-base"])
    }

    // MARK: Routes

    func testSquaresAreAboutOneKilometreAndFillGaps() {
        // 3 km north along one line, with only its two ends as fixes.
        let squares = TrophySources.RouteSummary.squares([(37.98, 23.72), (37.98 + 3 / 111.32, 23.72)])
        XCTAssertEqual(squares.count, 4)
        XCTAssertEqual(TrophySources.RouteSummary.squares([(37.98, 23.72), (37.9801, 23.7201)]).count, 1)
        XCTAssertTrue(TrophySources.RouteSummary.squares([(Double.nan, 0)]).isEmpty)
    }

    func testExplorerCountsDistinctSquaresAndHighGroundAddsClimb() {
        var s = TrophySources()
        s.routes = [TrophySources.RouteSummary(date: day(1), climbM: 120, squares: [1, 2, 3]),
                    TrophySources.RouteSummary(date: day(0), climbM: nil, squares: [1, 2]),
                    TrophySources.RouteSummary(date: day(2), climbM: 80, squares: [2, 3])]
        let explorer = progress(s, "explorer")
        XCTAssertEqual(explorer?.value, 3)
        XCTAssertEqual(progress(s, "high-ground")?.value, 200)
        XCTAssertEqual(progress(s, "first-route")?.crossed, [day(0)])
        XCTAssertEqual(s.events(calendar: cal)["explorer"]?.map(\.date), [day(0), day(1)])
    }

    func testHomeTurfCountsPassesAndRouteRowsWaitForRoutes() {
        var s = TrophySources()
        s.history.segmentPasses = (0..<20).map { TrophyEvent(date: day($0), group: "seg|\($0)") }
        XCTAssertEqual(progress(s, "home-turf")?.crossed, [day(19)])
        let e = TrophySources().events(calendar: cal)
        for id in ["explorer", "high-ground", "first-route", "home-turf"] { XCTAssertNil(e[id], id) }
    }

    // MARK: Water

    func testWellWateredCountsDaysNotEntries() {
        var s = TrophySources()
        s.waterDays = (0..<15).map { day($0) } + [day(3, hour: 20)]
        XCTAssertEqual(progress(s, "well-watered")?.value, 15)
        XCTAssertEqual(progress(s, "well-watered")?.crossed, [cal.startOfDay(for: day(14))])
        XCTAssertNil(TrophySources().events(calendar: cal)["well-watered"])
    }

    // MARK: Recorded history

    func testARotationCompletesWhenEveryRoutineWasDoneAndRestartsWhenTheOrderChanges() {
        let abc = ["a", "b", "c"]
        var h = TrophyHistory()
        h.rotation = [.init(date: day(0), routine: "a", order: abc), .init(date: day(1), routine: "a", order: abc),
                      .init(date: day(2), routine: "b", order: abc), .init(date: day(3), routine: "c", order: abc),
                      .init(date: day(4), routine: "a", order: ["a", "b"]), .init(date: day(5), routine: "c", order: abc),
                      .init(date: day(6), routine: "z", order: abc)]
        XCTAssertEqual(TrophyHistory.rotations(h.rotation).map(\.date), [day(3)])
        var s = TrophySources()
        s.history = h
        XCTAssertEqual(progress(s, "full-rotation")?.value, 1)
    }

    func testStepUpNeedsEverySetAtTheNewLoad() {
        XCTAssertTrue(TrophyHistory.stepDone(toKg: 62.5, reps: 8, sets: [(62.5, 8), (62.5, 9)]))
        XCTAssertFalse(TrophyHistory.stepDone(toKg: 62.5, reps: 8, sets: [(62.5, 8), (60, 8)]))
        XCTAssertFalse(TrophyHistory.stepDone(toKg: 62.5, reps: 8, sets: [(62.5, 7)]))
        XCTAssertFalse(TrophyHistory.stepDone(toKg: 62.5, reps: 8, sets: []))
    }

    func testFasterIsPerCentOffTheFirstPredictionAndTurningBackPaysEachNewLow() {
        var h = TrophyHistory()
        TrophyHistory.daily(&h.race5k, 1_500, at: day(0), calendar: cal)
        TrophyHistory.daily(&h.race5k, 1_480, at: day(0, hour: 20), calendar: cal)
        TrophyHistory.daily(&h.race5k, 1_480, at: day(1), calendar: cal)
        TrophyHistory.daily(&h.race5k, 1_450, at: day(2), calendar: cal)
        XCTAssertEqual(h.race5k.count, 2, "one a day, unchanged days not added")
        for (i, gap) in [1.0, 0.4, 0.6, -0.2].enumerated() { TrophyHistory.daily(&h.ageGap, gap, at: day(i), calendar: cal) }
        var s = TrophySources()
        s.history = h
        // The first saved value of day 0 was replaced by the evening's 1,480 s: 1,450 is 2 % off it.
        XCTAssertEqual(progress(s, "faster")?.value ?? 0, 30.0 / 1_480 * 100, accuracy: 1e-9)
        let back = progress(s, "turning-back")
        XCTAssertEqual(back?.value ?? 0, 1.2, accuracy: 1e-9)
        XCTAssertEqual(back?.crossed, [day(1), day(3)])
    }

    func testIntervalRoundsAddUpAndALogMergesByUnion() {
        var a = TrophyHistory(), b = TrophyHistory()
        a.timerRounds = [TrophyEvent(date: day(0), amount: 8), TrophyEvent(date: day(1), amount: 10)]
        b.timerRounds = [TrophyEvent(date: day(1), amount: 10), TrophyEvent(date: day(2), amount: 8)]
        a.loadSteps = [TrophyEvent(date: day(0), group: "Bench")]
        b.loadSteps = [TrophyEvent(date: day(0), group: "Bench"), TrophyEvent(date: day(0), group: "Squat")]
        let m = TrophyHistory.merged(a, b)
        XCTAssertEqual(m.timerRounds.map(\.amount), [8, 10, 8])
        XCTAssertEqual(m.loadSteps.map(\.group), ["Bench", "Squat"])
        var s = TrophySources()
        s.history = m
        XCTAssertEqual(progress(s, "interval-hours")?.value, 26)
        let data = try! JSONEncoder().encode(m)
        XCTAssertEqual(try! JSONDecoder().decode(TrophyHistory.self, from: data), m)
        let older = try! JSONDecoder().decode(TrophyHistory.self, from: Data(#"{"loadSteps":[]}"#.utf8))
        XCTAssertEqual(older, TrophyHistory(), "a record from before a list existed still reads")
    }

    // MARK: Whole Body

    private func sets(_ muscle: String, _ n: Int, on d: Int, helpers: [String] = []) -> [FitnessStrengthSet] {
        (0..<n).map { FitnessStrengthSet(date: day(d, hour: 9 + $0), exerciseId: muscle, primaryMuscleId: muscle,
                                         secondaryMuscleIds: helpers, weightKg: 50, reps: 8) }
    }

    func testAWholeBodyWeekNeedsOneDirectSetInEachOfSixGroups() {
        // Chest with triceps helping (half a set to arms, which does not count alone), back, shoulders, legs, core.
        var week = sets("chest", 1, on: 0, helpers: ["triceps"]) + sets("lower_back", 1, on: 1)
            + sets("shoulders", 1, on: 1) + sets("quads", 1, on: 2) + sets("abs", 1, on: 2) + sets("neck", 3, on: 2)
        XCTAssertTrue(TrophySources.wholeBodyWeeks(week, calendar: cal).isEmpty, "arms were only helped")
        week += sets("biceps", 1, on: 3)
        XCTAssertEqual(TrophySources.wholeBodyWeeks(week, calendar: cal), [day(3)])
        // The same again the next week counts a second week; more sets in a week count nothing more.
        let next = week.map { FitnessStrengthSet(date: $0.date.addingTimeInterval(7 * 86_400), exerciseId: $0.exerciseId,
                                                 primaryMuscleId: $0.primaryMuscleId, secondaryMuscleIds: $0.secondaryMuscleIds,
                                                 weightKg: 50, reps: 8) }
        var s = TrophySources()
        s.strengthSets = week + week + next
        XCTAssertEqual(progress(s, "whole-body")?.value, 2)
        XCTAssertNil(TrophySources.MajorGroup.of(.neck))
    }

    // MARK: Sober

    /// Clear Run counts the best stretch: Tier I at 30 days on the day it was reached, kept after a slip.
    func testClearRunKeepsItsBestStretchAfterASlip() {
        var s = TrophySources()
        let first = (1...35).map { TrophyEvent(date: day($0), amount: Double($0)) }
        let again = (1...4).map { TrophyEvent(date: day(40 + $0), amount: Double($0)) }
        s.soberDays = first + again
        let p = progress(s, TrophyCatalog.clearRun.id)
        XCTAssertEqual(p?.tier, 1)
        XCTAssertEqual(p?.value, 35)
        XCTAssertEqual(p?.crossed.first, day(30))
        XCTAssertTrue(TrophyCatalog.clearRun.isPrivate)
        XCTAssertNil(progress(TrophySources(), TrophyCatalog.clearRun.id), "no counter, no trophy")
    }
}
