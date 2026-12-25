import XCTest
@testable import NOOP_Staging

/// The diet plan's weekly check-in.
final class WeeklyCheckInTests: XCTestCase {
    private func days(eaten: Double?, goal: Double = 2000, protein: Double = 130, isBreak: Bool = false) -> [WeeklyCheckIn.Day] {
        (0..<7).map { .init(day: "2026-11-0\($0 + 2)", eaten: eaten, protein: eaten == nil ? nil : protein,
                            carbs: 200, fat: 70, goal: goal, isBreak: isBreak) }
    }

    private func input(trend: Double?, eaten: Double? = 2000, weighIns: Int = 5, planDays: Int = 30,
                       logCheck: Bool = false, aim: NutritionGoals.Aim = .lose, protein: Double = 130,
                       isBreak: Bool = false, goal: Double = 2000) -> WeeklyCheckIn.Input {
        .init(aim: aim, paceFraction: 0.005, weightKg: 80, trendKgPerWeek: trend, weighIns: weighIns,
              days: days(eaten: eaten, goal: goal, protein: protein, isBreak: isBreak), planDays: planDays, logCheckActive: logCheck,
              goalKcal: goal, proteinTarget: 125, carbTarget: 200, fatTarget: 70, eating: .balanced)
    }

    func testOnPaceNeedsNothing() {
        let r = WeeklyCheckIn.review(input(trend: -0.35))   // plan −0.40
        XCTAssertEqual(r.verdict, .onPace)
        XCTAssertNil(r.offer)
        XCTAssertTrue(r.nudges.isEmpty)
    }

    func testOnGoalButSlowerLowersTheGoalByAtMost150() {
        let r = WeeklyCheckIn.review(input(trend: -0.1))
        XCTAssertEqual(r.verdict, .slower)
        XCTAssertEqual(r.offer, -150, "0.3 kg a week is 330 kcal a day, capped at 150")
        let faster = WeeklyCheckIn.review(input(trend: -0.55))
        XCTAssertEqual(faster.verdict, .faster)
        XCTAssertEqual(faster.offer, 150, "0.15 kg a week is 165 kcal, capped")
    }

    func testEatingOverTheGoalIsTheNudgeNotTheOffer() {
        let r = WeeklyCheckIn.review(input(trend: -0.1, eaten: 2300))
        XCTAssertNil(r.offer)
        XCTAssertEqual(r.nudges.first, .overGoal(avg: 300, days: 7))
        XCTAssertNotNil(r.heldBecause)
    }

    func testTheOfferWaitsForAWeekThatCanTell() {
        XCTAssertNil(WeeklyCheckIn.review(input(trend: -0.1, planDays: 10)).offer, "first two weeks")
        XCTAssertNil(WeeklyCheckIn.review(input(trend: -0.1, weighIns: 2)).offer, "too few weigh-ins")
        XCTAssertNil(WeeklyCheckIn.review(input(trend: -0.1, logCheck: true)).offer, "the log check already corrects")
        XCTAssertNil(WeeklyCheckIn.review(input(trend: -0.1, isBreak: true)).offer, "a diet-break week")
        XCTAssertEqual(WeeklyCheckIn.review(input(trend: -0.1, weighIns: 2)).nudges, [.weighIns(count: 2)])
    }

    func testNeverUnderTheFloor() {
        let r = WeeklyCheckIn.review(input(trend: -0.1, eaten: 1260, goal: 1260))
        XCTAssertEqual(r.offer, -60, "down to 1,200 and no further")
        let atFloor = WeeklyCheckIn.review(input(trend: -0.1, eaten: 1210, goal: 1210))
        XCTAssertNil(atFloor.offer)
    }

    func testProteinAndLoggingNudges() {
        let r = WeeklyCheckIn.review(input(trend: -0.4, protein: 90))
        XCTAssertEqual(r.nudges, [.protein(avg: 90, target: 125, days: 7)])
        let thin = WeeklyCheckIn.review(input(trend: nil, eaten: nil))
        XCTAssertEqual(thin.verdict, .unknown)
        XCTAssertEqual(thin.nudges, [.logging(days: 0)])
    }

    func testKeepingAndRecompSayWhichWayTheWeightMoves() {
        XCTAssertEqual(WeeklyCheckIn.review(input(trend: -0.05, aim: .recomp)).verdict, .holding)
        XCTAssertEqual(WeeklyCheckIn.review(input(trend: -0.3, aim: .recomp)).verdict, .losing)
        XCTAssertNil(WeeklyCheckIn.review(input(trend: -0.3, aim: .recomp)).offer)
    }

    func testTheAdjustmentRidesOnTheDeficitOnly() {
        var g = NutritionGoals()
        g.aim = .lose; g.paceFraction = 0.005; g.goalWeightKg = 70; g.calorieAdjustment = -150
        let t = NutritionTargets.make(goals: g, burned: [], bmr24h: 1600, weightKg: 80)
        XCTAssertEqual(t.calories, (1600 * 1.4 - 440 - 150).rounded())
        g.aim = .recomp
        XCTAssertEqual(NutritionTargets.make(goals: g, burned: [], bmr24h: 1600, weightKg: 80).calories, (1600 * 1.4).rounded())
    }
}
