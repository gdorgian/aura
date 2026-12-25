import XCTest
@testable import NOOP_Staging

/// The goal's pace as a share of body weight, recomposition and the safety lines.
final class NutritionPlanTests: XCTestCase {
    private func goals(_ aim: NutritionGoals.Aim, pace: Double? = 0.005, goal: Double? = 78) -> NutritionGoals {
        var g = NutritionGoals()
        g.aim = aim; g.paceFraction = pace; g.goalWeightKg = goal
        return g
    }

    func testThePaceFollowsTheDaysWeight() {
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.lose), weightKg: 84, allowsDeficit: true), -462)
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.lose), weightKg: 80, allowsDeficit: true), -440)
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.gain, pace: 0.0025, goal: 90), weightKg: 84, allowsDeficit: true), 231)
    }

    func testAnOlderSaveKeepsItsKcalPace() {
        var g = goals(.lose, pace: nil, goal: nil)
        g.pace = 400
        XCTAssertEqual(NutritionTargets.shift(goals: g, weightKg: 84, allowsDeficit: true), -400)
    }

    func testAtTheGoalAndInRecompThereIsNoShift() {
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.lose), weightKg: 77.9, allowsDeficit: true), 0)
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.gain, goal: 80), weightKg: 80, allowsDeficit: true), 0)
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.recomp), weightKg: 84, allowsDeficit: true), 0)
    }

    func testNoDeficitWhereNoneMayBePlannedAndNeverUnder1200() {
        XCTAssertEqual(NutritionTargets.shift(goals: goals(.lose), weightKg: 84, allowsDeficit: false), 0)
        let t = NutritionTargets.make(goals: goals(.lose, pace: 0.01, goal: 50), burned: [], bmr24h: 900, weightKg: 60)
        XCTAssertEqual(t.calories, 1200, "900 × 1.4 = 1,260 maintenance, minus 660, held at 1,200")
    }
}

/// Ways of eating and fasting (ADA consensus 2019, Harvie et al. 2011).
final class NutritionEatingTests: XCTestCase {
    func testEachWayOfEatingSplitsWhatProteinLeaves() {
        let balanced = NutritionTargets.split(calories: 2000, protein: 125, eating: .balanced)
        XCTAssertEqual(balanced.fat, 67, "30 % of 2,000 kcal")
        XCTAssertEqual(balanced.carbs, 224, "what 67 g of fat leaves")
        XCTAssertEqual(NutritionTargets.split(calories: 2000, protein: 125, eating: .lowFat).fat, 44, "20 %")
        let lowCarb = NutritionTargets.split(calories: 2000, protein: 125, eating: .lowCarb)
        XCTAssertEqual(lowCarb.carbs, 175, "35 % of energy")
        XCTAssertEqual(lowCarb.fat, 89)
        let keto = NutritionTargets.split(calories: 2000, protein: 125, eating: .keto)
        XCTAssertEqual(keto.carbs, 30)
        XCTAssertEqual(keto.fat, 153)
    }

    func testFiveTwoKeepsTheWeek() {
        var g = NutritionGoals()
        g.fasting = .fiveTwo; g.lowDays = [2, 5]
        XCTAssertEqual(NutritionTargets.fiveTwo(dailyKcal: 2000, goals: g, weekday: 2), 650)
        let other = NutritionTargets.fiveTwo(dailyKcal: 2000, goals: g, weekday: 3) ?? 0
        XCTAssertEqual(other, 2540)
        XCTAssertEqual(other * 5 + 650 * 2, 2000 * 7, accuracy: 1)
        g.lowDays = [2]
        XCTAssertNil(NutritionTargets.fiveTwo(dailyKcal: 2000, goals: g, weekday: 2), "two low days or none")
    }

    func testALowDayHoldsProteinAndSkipsTraining() {
        var g = NutritionGoals()
        g.fasting = .fiveTwo; g.lowDays = [2, 5]
        let low = NutritionTargets.make(goals: g, burned: [], bmr24h: 1500, weightKg: 70, weekday: 2)
        XCTAssertTrue(low.isLowDay)
        XCTAssertEqual(low.calories, 650)
        XCTAssertEqual(low.protein, 112, "1.6 g/kg, within the day")
        XCTAssertFalse(NutritionTargets.make(goals: g, burned: [], bmr24h: 1500, weightKg: 70, allowsDeficit: false, weekday: 2).isLowDay)
    }

    func testTheWindowReplacesTheKitchenMark() {
        let dayStart = 1_800_000_000
        let marks = LogTimeline.ahead(bedtime: 23 * 60, dayStart: dayStart, now: dayStart + 9 * 3600, eats: true, windowEnd: 19 * 60)
        XCTAssertEqual(marks.map(\.kind), ["window", "kitchen", "bedtime"])
        XCTAssertEqual(marks[0].at, dayStart + 11 * 3600)
        XCTAssertEqual(marks[1].at, dayStart + 19 * 3600)
    }
}

/// The protein line says what the chosen amount is for (it said 1.6 g whatever was chosen).
@MainActor
final class ProteinNoteTests: XCTestCase {
    func testTheLineFollowsTheChip() {
        XCTAssertTrue(NoopNutritionGoalsSheet.proteinNote(1.2).contains("0.8 g"))
        XCTAssertTrue(NoopNutritionGoalsSheet.proteinNote(1.6).contains("1.6 g"))
        XCTAssertTrue(NoopNutritionGoalsSheet.proteinNote(2.0).contains("top of the 1.4 to 2.0 g"))
        XCTAssertNotEqual(NoopNutritionGoalsSheet.proteinNote(1.2), NoopNutritionGoalsSheet.proteinNote(2.0))
    }
}

/// Diet breaks (ICECAP 2021, MATADOR 2018).
final class DietBreakTests: XCTestCase {
    private func goals(_ b: NutritionGoals.Breaks) -> NutritionGoals {
        var g = NutritionGoals()
        g.aim = .lose; g.paceFraction = 0.005; g.goalWeightKg = 70; g.breaks = b; g.planStart = "2026-11-02"
        return g
    }

    func testThreePlusOneRestsTheFourthWeek() {
        let g = goals(.threeOne)
        XCTAssertFalse(g.isBreak(day: "2026-11-02"))
        XCTAssertFalse(g.isBreak(day: "2026-11-22"), "day 20, still the third week")
        XCTAssertTrue(g.isBreak(day: "2026-11-23"), "day 21, the fourth week")
        XCTAssertTrue(g.isBreak(day: "2026-11-29"))
        XCTAssertFalse(g.isBreak(day: "2026-11-30"), "day 28, the next cycle")
        XCTAssertFalse(g.isBreak(day: "2026-10-30"), "before the plan")
    }

    func testTwoPlusTwoAndOnlyWhileLosing() {
        XCTAssertTrue(goals(.twoTwo).isBreak(day: "2026-11-16"), "day 14")
        XCTAssertFalse(goals(.off).isBreak(day: "2026-11-16"))
        var gain = goals(.twoTwo); gain.aim = .gain
        XCTAssertFalse(gain.isBreak(day: "2026-11-16"))
    }

    func testABreakDayEatsAtMaintenance() {
        let t = NutritionTargets.make(goals: goals(.threeOne), burned: [], bmr24h: 1500, weightKg: 80, day: "2026-11-23")
        XCTAssertTrue(t.isBreak)
        XCTAssertEqual(t.calories, t.maintenance.kcal)
        XCTAssertLessThan(NutritionTargets.make(goals: goals(.threeOne), burned: [], bmr24h: 1500, weightKg: 80,
                                                day: "2026-11-22").calories, t.maintenance.kcal)
    }
}
