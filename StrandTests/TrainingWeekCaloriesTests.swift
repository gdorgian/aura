import XCTest
@testable import NOOP_Staging

/// A06.2 (accuracy audit, 19 Dec 2026): at maintenance, an ordinary repeating training week keeps the weekly
/// calories. The training days' extra comes out of the rest days, which maintenance already over-feeds.
final class TrainingWeekCaloriesTests: XCTestCase {

    /// 400 active kcal on five days and 1,100 on two, repeated.
    private let week: [Double] = [400, 1_100, 400, 400, 1_100, 400, 400]

    func testARepeatingWeekAddsNothingOverTheWeek() {
        let history: [Double?] = week + week
        var bonuses: [Double] = []
        var past = history
        for today in week {
            bonuses.append(NutritionTargets.trainingBonus(activeToday: today, activeHistory: past))
            past = Array(past.dropFirst()) + [today]
        }
        XCTAssertEqual(bonuses.reduce(0, +), 0, accuracy: 35, "\(bonuses)")
        XCTAssertGreaterThan(bonuses[1], 0, "a training day still gets more")
        XCTAssertLessThan(bonuses[0], 0, "a rest day gives back its share")
    }

    func testTheWeeklyGoalHoldsAtMaintenance() {
        let burned: [Double?] = Array(repeating: 2_500, count: 14)
        var past: [Double?] = week + week
        var total = 0.0
        for today in week {
            total += NutritionTargets.make(goals: NutritionGoals(), burned: burned, bmr24h: nil, weightKg: 80,
                                           activeToday: today, activeHistory: past).calories
            past = Array(past.dropFirst()) + [today]
        }
        XCTAssertEqual(total, 7 * 2_500, accuracy: 35)
    }
}
