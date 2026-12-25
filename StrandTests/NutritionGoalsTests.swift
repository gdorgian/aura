import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

final class NutritionGoalsTests: XCTestCase {

    func testMeasuredBurnSetsMaintenanceAndTheAimMovesIt() {
        let burned: [Double?] = [2600, nil, 2500, 2700, 2400, 2600, 300]
        var goals = NutritionGoals()
        goals.aim = .lose
        goals.pace = 500
        let t = NutritionTargets.make(goals: goals, burned: burned, bmr24h: 1800, weightKg: 80)
        XCTAssertTrue(t.maintenance.measured, "five plausible measured days are enough")
        XCTAssertEqual(t.maintenance.days, 5, "a 300 kcal day is a strap off, not a day")
        XCTAssertEqual(t.maintenance.kcal, 2560)
        XCTAssertEqual(t.calories, 2060)
        XCTAssertEqual(t.protein, 128, "1.6 g per kg")
        XCTAssertEqual(t.fat, (2060 * 0.3 / 9).rounded())
        XCTAssertEqual(t.carbs, ((2060 - 128 * 4 - t.fat * 9) / 4).rounded())
    }

    func testTooFewMeasuredDaysFallBackToTheFormula() {
        let t = NutritionTargets.make(goals: NutritionGoals(), burned: [2500, 2600], bmr24h: 1700, weightKg: 70)
        XCTAssertFalse(t.maintenance.measured)
        XCTAssertEqual(t.maintenance.kcal, 2380)
        XCTAssertEqual(t.calories, 2380, "keep: maintenance itself")
    }

    func testTheGoalNeverGoesUnder1200AndAnOverrideWins() {
        var goals = NutritionGoals()
        goals.aim = .lose
        goals.pace = 1000
        let low = NutritionTargets.make(goals: goals, burned: [], bmr24h: 1000, weightKg: 50)
        XCTAssertEqual(low.calories, 1200)
        goals.calorieOverride = 1850
        let mine = NutritionTargets.make(goals: goals, burned: [], bmr24h: 1000, weightKg: 50)
        XCTAssertEqual(mine.calories, 1850)
    }

    func testProgressReadsTargetsAndLimits() {
        let t = NutritionTargets.make(goals: NutritionGoals(), burned: [], bmr24h: 1700, weightKg: 75)
        let eaten = Nutrients([.protein: 60, .sodium: 2500, .carbs: 100, .fat: 30])
        let protein = t.progress(.protein, eaten: eaten)!
        XCTAssertFalse(protein.isLimit)
        XCTAssertEqual(protein.left, 60, "120 g target, 60 eaten")
        let sodium = t.progress(.sodium, eaten: eaten)!
        XCTAssertTrue(sodium.isLimit)
        XCTAssertTrue(sodium.over)
        XCTAssertEqual(sodium.left, -200)
        let energy = t.progress(.energy, eaten: eaten)!
        XCTAssertEqual(energy.eaten, 100 * 4 + 60 * 4 + 30 * 9, "energy from macros when no figure was logged")
    }

    func testNetEnergyCallsTheSmallMiddleBalance() {
        XCTAssertEqual(NetEnergy(eaten: 2000, burned: 2500).status, .deficit)
        XCTAssertEqual(NetEnergy(eaten: 2550, burned: 2500).status, .balance)
        XCTAssertEqual(NetEnergy(eaten: 2800, burned: 2500).status, .surplus)
    }

    func testGoalsRoundTripThroughDefaults() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "goals-\(UUID())"))
        var g = NutritionGoals()
        g.aim = .gain
        g.calorieOverride = 3000
        g.save(d)
        XCTAssertEqual(NutritionGoals.load(d), g)
    }

    // MARK: Training

    func testTrainingAddsOnlyWhatIsBeyondAUsualDay() {
        let usual: [Double?] = Array(repeating: 600, count: 14)
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 400, activeHistory: usual), 0, "a normal morning adds nothing")
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 1_134, activeHistory: usual), 530)
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 9_000, activeHistory: usual), NutritionTargets.maxTraining)
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 1_500, activeHistory: [600, 600]), 0, "too few days to know usual")
    }

    /// A rest day's give-back grows with the day: at 09:00 only its first 9/24, by the day's end all of it
    /// (review 20 Dec 2026).
    func testTheRestDayGiveBackGrowsWithTheDay() {
        let week: [Double?] = [400, 1_100, 400, 400, 1_100, 400, 400]
        let usual = week + week   // usual 600, share 2,000 / 14 ≈ 143
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 150, activeHistory: usual, dayFraction: 9.0 / 24), -50)
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 400, activeHistory: usual, dayFraction: 1), -140)
        XCTAssertEqual(NutritionTargets.trainingBonus(activeToday: 400, activeHistory: usual), -140, "a finished day")
    }

    func testTheGoalCarriesTheTrainingAndCanTurnItOff() {
        let burned: [Double?] = Array(repeating: 2_500, count: 14)
        let active: [Double?] = Array(repeating: 600, count: 14)
        var goals = NutritionGoals()
        let on = NutritionTargets.make(goals: goals, burned: burned, bmr24h: nil, weightKg: 75, activeToday: 1_100, activeHistory: active)
        XCTAssertEqual(on.training, 500)
        XCTAssertEqual(on.calories, 3_000)
        goals.followsTraining = false
        let off = NutritionTargets.make(goals: goals, burned: burned, bmr24h: nil, weightKg: 75, activeToday: 1_100, activeHistory: active)
        XCTAssertEqual(off.calories, 2_500)
    }

    func testOlderSavedGoalsStillLoadAndFollowTraining() throws {
        let old = #"{"aim":"keep","pace":400,"proteinPerKg":1.6,"fiberGrams":30,"sodiumMg":2300,"addedSugarGrams":50,"waterMl":2500}"#
        let g = try JSONDecoder().decode(NutritionGoals.self, from: Data(old.utf8))
        XCTAssertTrue(g.addsTraining)
    }

    func testAfterTrainingDoseAndWindow() {
        XCTAssertEqual(AfterTraining.dose(weightKg: 75), 25)
        XCTAssertEqual(AfterTraining.dose(weightKg: 50), 20)
        XCTAssertEqual(AfterTraining.dose(weightKg: 160), 40)
        let now = 100_000
        XCTAssertEqual(AfterTraining.session([(start: now - 4_000, end: now - 600, sport: "running")], now: now)?.sport, "running")
        XCTAssertNil(AfterTraining.session([(start: now - 9_000, end: now - 7_300, sport: "running")], now: now), "window closed")
        XCTAssertNil(AfterTraining.session([(start: now - 1_200, end: now - 600, sport: "walk")], now: now), "10 min is not a session")
    }

    // MARK: One maintenance

    private let body = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male")

    func testTheGoalIsBuiltOnTheMaintenanceCardsFigure() {
        let strapDays = (1...10).map { back -> MaintenanceModel.Day in
            MaintenanceModel.Day(day: String(format: "2026-02-%02d", 28 - back), burnKcal: 2_640, wornShare: 1)
        }
        let model = MaintenanceModel.estimate(days: strapDays, weighIns: [], bodyFatPercent: nil, profile: body, today: "2026-03-01")!
        let burned: [Double?] = Array(repeating: 3_100, count: 14)
        let t = NutritionTargets.make(goals: NutritionGoals(), burned: burned, bmr24h: nil, weightKg: 80, model: model)
        XCTAssertEqual(t.maintenance.kcal, 2_640, "the card's figure, not the strap's two-week average")
        XCTAssertTrue(t.maintenance.measured)
        XCTAssertEqual(t.calories, 2_640)
    }

    func testAFirstGuessIsNotMeasured() {
        let model = MaintenanceModel.estimate(days: [], weighIns: [], bodyFatPercent: nil, profile: body, today: "2026-03-01")!
        let t = NutritionTargets.make(goals: NutritionGoals(), burned: [], bmr24h: nil, weightKg: 80, model: model)
        XCTAssertFalse(t.maintenance.measured)
        XCTAssertEqual(t.maintenance.kcal, model.kcal.rounded())
    }
}
