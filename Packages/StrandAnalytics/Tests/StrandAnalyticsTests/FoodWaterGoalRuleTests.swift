import XCTest
@testable import StrandAnalytics

/// A07.2 (accuracy audit, 19 Dec 2026): Food's "Reaching your water goal" is the Water page's day hit.
final class FoodWaterGoalRuleTests: XCTestCase {

    private func day(water: Double, goal: Double) -> FoodDayFacts {
        FoodDayFacts(day: "2026-12-01", kcal: 2_000, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                     lastMealTs: nil, bedTs: nil, entries: 3, waterMl: water, waterGoalMl: goal)
    }

    func testFoodAndWaterAgreeOnAHit() {
        XCTAssertTrue(HydrationEngine.dayHit(totalML: 2_100, needML: 2_500))
        XCTAssertEqual(FoodHabit.waterGoal.answer(day(water: 2_100, goal: 2_500), kcalGoal: 2_000, weightKg: 75), true)
        XCTAssertEqual(FoodHabit.waterGoal.answer(day(water: 1_900, goal: 2_500), kcalGoal: 2_000, weightKg: 75), false)
    }
}
