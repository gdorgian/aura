import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Meals other apps wrote to Health come into the food log with their nutrients, end a fast like Aura's own
/// food, and say which app logged them.
final class OtherAppMealsTests: XCTestCase {
    private func sample(_ start: Int, _ n: Nutrient, _ v: Double, app: String = "Bevel", meal: String? = nil,
                        name: String? = nil, id: String) -> OtherAppMeals.Sample {
        .init(start: start, nutrient: n, value: v, app: app, meal: meal, name: name, id: id)
    }

    func testSamplesOfOneBevelMealJoinWithTheirMacros() {
        let meals = OtherAppMeals.group([sample(1_000, .energy, 300, meal: "m1", name: "Pizza", id: "a"),
                                         sample(1_000, .protein, 12, meal: "m1", id: "b"),
                                         sample(1_000, .energy, 120, meal: "m1", id: "c"),
                                         sample(9_000, .energy, 50, meal: "m2", id: "d")])
        XCTAssertEqual(meals.map(\.kcal), [420, 50])
        XCTAssertEqual(meals.first?.nutrients[.protein], 12)
        XCTAssertEqual(meals.first?.name, "Pizza")
        XCTAssertEqual(meals.first?.id, "m1")
    }

    func testLooseSamplesJoinWithinTenMinutesPerApp() {
        let meals = OtherAppMeals.group([sample(0, .energy, 100, app: "A", id: "1"), sample(300, .energy, 100, app: "A", id: "2"),
                                         sample(300, .energy, 80, app: "B", id: "3"), sample(2_000, .energy, 50, app: "A", id: "4")])
        XCTAssertEqual(meals.count, 3)
        XCTAssertEqual(meals.first { $0.app == "A" && $0.start == 0 }?.kcal, 200)
    }

    func testAMealBecomesAReadOnlyHealthFoodRowNamedAfterItsApp() {
        let meal = OtherAppMeal(start: 50_000, app: "Bevel", id: "m1", name: nil, nutrients: Nutrients([.energy: 600, .fat: 20]))
        let rows = OtherAppMeals.rows(meal)
        XCTAssertTrue(OtherAppMeals.isImported(rows.entry.id))
        XCTAssertEqual(rows.entry.source, LogBook.Source.health.rawValue)
        XCTAssertEqual(rows.entry.amount, 600)
        XCTAssertEqual(rows.food.brand, "Bevel")
        XCTAssertEqual(rows.food.nutrients[.fat], 20)
    }

    func testABevelMealEndsTheFastAndNamesTheApp() {
        let rows = OtherAppMeals.rows(OtherAppMeal(start: 50_000, app: "Bevel", id: "m1", nutrients: Nutrients([.energy: 600])))
        let own = LogEntryRow(id: "f1", deviceId: "d", item: FoodLog.item, day: "2026-12-04", start: 10_000, amount: 500,
                              source: "tap", createdAt: 10_000)
        let state = FastLog.current(entries: [own, rows.entry], foods: [rows.food.id: rows.food], rule: .clean, now: 60_000)
        XCTAssertEqual(state?.start, 50_000)
        XCTAssertEqual(state?.app, "Bevel")
    }

    func testASmallCleanSnackFromAnotherAppLeavesTheFastRunning() {
        let rows = OtherAppMeals.rows(OtherAppMeal(start: 50_000, app: "Bevel", id: "m1", nutrients: Nutrients([.energy: 15])))
        let own = LogEntryRow(id: "f1", deviceId: "d", item: FoodLog.item, day: "2026-12-04", start: 10_000, amount: 500,
                              source: "tap", createdAt: 10_000)
        let state = FastLog.current(entries: [own, rows.entry], foods: [rows.food.id: rows.food], rule: .clean, now: 60_000)
        XCTAssertEqual(state?.start, 10_000)
        XCTAssertNil(state?.app)
    }
}
