import XCTest
@testable import StrandAnalytics

final class FoodBodyEngineTests: XCTestCase {

    private func key(_ i: Int) -> String { CorrelationEngine.shiftDay("2026-09-01", by: i)! }

    /// 40 logged days; every third day has a late dinner, and the night after those has lower HRV.
    private func sample(lateHurts: Bool) -> (days: [FoodDayFacts], hrv: [String: Double], sleep: [String: Double]) {
        var days: [FoodDayFacts] = [], hrv: [String: Double] = [:], sleep: [String: Double] = [:]
        for i in 0..<40 {
            let late = i % 3 == 0
            let bed = 1_788_000_000 + i * 86_400
            days.append(FoodDayFacts(day: key(i), kcal: 2200, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                                     lastMealTs: bed - (late ? 3600 : 5 * 3600), bedTs: bed, entries: 4))
            let wobble = Double((i * 7) % 5) - 2
            hrv[key(i + 1)] = (lateHurts && late ? 52 : 62) + wobble
            sleep[key(i + 1)] = 440 + wobble * 3
        }
        return (days, hrv, sleep)
    }

    func testALateMealThatLowersHRVIsFound() {
        let s = sample(lateHurts: true)
        let r = FoodBodyEngine.report(days: s.days, outcomes: [.hrv: s.hrv, .sleep: s.sleep], kcalGoal: 2200, weightKg: 75)
        XCTAssertFalse(r.isLearning)
        XCTAssertEqual(r.findings.first?.habit, .lateMeal)
        XCTAssertEqual(r.findings.first?.outcome, .hrv)
        XCTAssertFalse(r.findings.first!.isGood)
        XCTAssertTrue(r.findings.first!.change.hasPrefix("HRV 1"), r.findings.first!.change)
    }

    func testNoEffectSaysNothing() {
        let s = sample(lateHurts: false)
        let r = FoodBodyEngine.report(days: s.days, outcomes: [.hrv: s.hrv, .sleep: s.sleep], kcalGoal: 2200, weightKg: 75)
        XCTAssertTrue(r.findings.isEmpty, "\(r.findings.map(\.change))")
    }

    func testPartlyLoggedDaysDoNotCount() {
        let s = sample(lateHurts: true)
        let thin = s.days.map { FoodDayFacts(day: $0.day, kcal: 300, protein: 10, fiber: 2, alcohol: 0, lateCaffeineMg: 0,
                                             lastMealTs: $0.lastMealTs, bedTs: $0.bedTs, entries: 1) }
        let r = FoodBodyEngine.report(days: thin, outcomes: [.hrv: s.hrv], kcalGoal: 2200, weightKg: 75)
        XCTAssertEqual(r.loggedDays, 0)
        XCTAssertTrue(r.isLearning)
    }

    func testItWaitsForTwoWeeksOfNights() {
        let s = sample(lateHurts: true)
        let r = FoodBodyEngine.report(days: Array(s.days.prefix(10)), outcomes: [.hrv: s.hrv], kcalGoal: 2200, weightKg: 75)
        XCTAssertTrue(r.isLearning)
        XCTAssertEqual(r.pairedDays, 10)
        XCTAssertTrue(r.findings.isEmpty)
    }

    func testLateSugarThatShortensSleepIsFound() {
        var days: [FoodDayFacts] = [], sleep: [String: Double] = [:]
        for i in 0..<40 {
            let sweet = i % 3 == 0
            let bed = 1_788_000_000 + i * 86_400
            days.append(FoodDayFacts(day: key(i), kcal: 2200, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                                     lastMealTs: bed - 5 * 3600, bedTs: bed, entries: 4, lateSugarG: sweet ? 30 : 0))
            sleep[key(i + 1)] = (sweet ? 400 : 450) + Double((i * 7) % 5) - 2
        }
        let r = FoodBodyEngine.report(days: days, outcomes: [.sleep: sleep], kcalGoal: 2200, weightKg: 75)
        XCTAssertEqual(r.findings.first?.habit, .lateSugar)
        XCTAssertFalse(r.findings.first!.isGood)
    }

    func testDaysWithNoWaterLoggedAreUnknown() {
        let d = FoodDayFacts(day: key(0), kcal: 2200, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                             lastMealTs: nil, bedTs: nil, entries: 4)
        XCTAssertNil(FoodHabit.waterGoal.answer(d, kcalGoal: 2200, weightKg: 75))
        let wet = FoodDayFacts(day: key(0), kcal: 2200, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                               lastMealTs: nil, bedTs: nil, entries: 4, waterMl: 2600, waterGoalMl: 2500)
        XCTAssertEqual(FoodHabit.waterGoal.answer(wet, kcalGoal: 2200, weightKg: 75), true)
    }
}
