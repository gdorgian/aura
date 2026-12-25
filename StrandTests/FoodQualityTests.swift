import XCTest
import WhoopStore
@testable import NOOP_Staging

final class FoodQualityTests: XCTestCase {
    private let targets = NutritionTargets.make(goals: NutritionGoals(), burned: [], bmr24h: 1500, weightKg: 70) // 2,100 kcal

    private func food(_ name: String, kcal: Double, grams: Double? = nil, extra: [Nutrient: Double] = [:]) -> FoodLogRow {
        var n = Nutrients(extra)
        n[.energy] = kcal
        return FoodLogRow(id: UUID().uuidString, deviceId: "d", name: name, grams: grams, source: "manual", nutrients: n, createdAt: 0)
    }

    func testNamesFindTheirGroupProcessedBeforeRed() {
        XCTAssertEqual(FoodQuality.group(of: "Bacon cheeseburger"), .processedMeat)
        XCTAssertNil(FoodQuality.group(of: "Chicken gyro"), "poultry is not red meat")
        XCTAssertEqual(FoodQuality.group(of: "Pork gyro"), .redMeat)
        XCTAssertEqual(FoodQuality.group(of: "Turkey bacon"), .processedMeat, "processed is processed")
        XCTAssertEqual(FoodQuality.group(of: "Grilled salmon"), .fish)
        XCTAssertEqual(FoodQuality.group(of: "Greek salad"), .vegetables)
        XCTAssertEqual(FoodQuality.group(of: "Porridge oats"), .wholeGrains)
        XCTAssertNil(FoodQuality.group(of: "Coca-Cola"))
        XCTAssertEqual(FoodQuality.group(of: "Lamb moussaka with béchamel"), .redMeat, "\"ham\" is not in béchamel")
        XCTAssertNil(FoodQuality.group(of: "Goat cheese"), "\"oat\" is not in goat")
        XCTAssertEqual(FoodQuality.group(of: "Ham sandwich"), .processedMeat)
        XCTAssertEqual(FoodQuality.group(of: "Blueberries"), .fruit)
    }

    func testTheScoreStaysLockedUntilEnoughIsLogged() {
        let q = FoodQuality.score(foods: [food("Apple", kcal: 95)], targets: targets)
        XCTAssertNil(q.score)
        XCTAssertEqual(q.toUnlock, 800 - 95, "40 % of 2,100 is 840, capped at 800")
    }

    func testAGoodDayScoresOptimalAndABadDayLow() {
        let good = FoodQuality.score(foods: [
            food("Oat porridge", kcal: 350, grams: 80), food("Greek salad", kcal: 300, grams: 400),
            food("Grilled salmon", kcal: 450, grams: 150), food("Apple and banana", kcal: 200, grams: 250),
            food("Lentil soup", kcal: 300, grams: 300), food("Olive oil", kcal: 120, grams: 14),
            food("Rice", kcal: 300),
        ], targets: targets)
        XCTAssertEqual(good.band, .optimal, "\(String(describing: good.score))")
        let bad = FoodQuality.score(foods: [
            food("Bacon and sausage", kcal: 900, grams: 150), food("Cola", kcal: 400, extra: [.addedSugar: 110]),
            food("Crisps", kcal: 800, extra: [.sodium: 4000]), food("Beer", kcal: 600, extra: [.alcohol: 56]),
            food("Burger", kcal: 900, grams: 250),
        ], targets: targets)
        XCTAssertEqual(bad.band, .low, "\(String(describing: bad.score))")
        XCTAssertEqual(bad.contributions.first { $0.group == .processedMeat }?.points, -10)
        XCTAssertEqual(bad.contributions.first { $0.group == .alcohol }?.points, -10, "four drinks")
    }

    func testLimitsAreFreeUntilTheyAreCrossed() {
        let q = FoodQuality.score(foods: [food("Toast", kcal: 900, extra: [.sodium: 2000, .addedSugar: 40])], targets: targets)
        XCTAssertEqual(q.contributions.first { $0.group == .sodium }?.points, 0)
        XCTAssertEqual(q.contributions.first { $0.group == .addedSugar }?.points, 0)
    }

    func testBalanceRewardsBeingNearTheGoal() {
        let near = FoodQuality.score(foods: [food("Pasta", kcal: 2000)], targets: targets)
        XCTAssertEqual(near.balance, 20)
        let far = FoodQuality.score(foods: [food("Pasta", kcal: 3300)], targets: targets)
        XCTAssertEqual(far.balance, 0)
    }
}
