import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// A07.1 (accuracy audit, 19 Dec 2026): the water goal leaves food its share until the day's food is logged in
/// full. One old snack cannot change today's goal, and food water is never counted twice.
@MainActor
final class HydrationFoodDayTests: XCTestCase {

    private func food(_ name: String, kcal: Double, grams: Double, water: Double, serving: String? = nil) -> (entry: LogEntryRow, food: FoodLogRow) {
        let id = UUID().uuidString
        return (LogEntryRow(id: id, deviceId: LogBook.deviceId, item: FoodLog.item, day: "2026-12-14", start: 0,
                            amount: kcal, unit: "kcal", source: "sheet", createdAt: 0),
                FoodLogRow(id: id, deviceId: LogBook.deviceId, name: name, serving: serving, grams: grams, source: "manual",
                           nutrients: Nutrients([.energy: kcal, .water: water, .carbs: 10]), createdAt: 0))
    }

    private let body = HydrationEngine.Body(age: 35, sex: "male", weightKg: 80)
    private func need(foodLogged: Bool) -> Int {
        HydrationEngine.need(body: body, pal: 1.5, weather: nil, foodLogged: foodLogged).totalML
    }

    func testOneOldSnackDoesNotChangeTodaysGoal() {
        let days = ["2026-12-14": FoodLog.Day(foods: [food("Apple", kcal: 95, grams: 180, water: 150)])]
        let today = "2026-12-20"
        let withSnack = need(foodLogged: Repository.isCompleteFoodDay(today, food: days, marks: [:]))
        let without = need(foodLogged: Repository.isCompleteFoodDay(today, food: [:], marks: [:]))
        XCTAssertEqual(withSnack, without)
        XCTAssertEqual(Double(without), 2_250, accuracy: 10, "the audit's 35-year-old man, 80 kg, PAL 1.5")
    }

    func testAPartialDayKeepsTheFoodShareAndCountsOnlyDrinks() {
        let partial = FoodLog.Day(foods: [food("Apple", kcal: 95, grams: 180, water: 150),
                                          food("Black coffee", kcal: 2, grams: 240, water: 238, serving: "1 cup")])
        XCTAssertFalse(Repository.isCompleteFoodDay("d", food: ["d": partial], marks: [:]))
        let counted = Repository.countedFoodWater(partial, complete: false)
        XCTAssertEqual(counted, Repository.foodWater(partial.foods[1].food), accuracy: 0.5, "the coffee, not the apple")
    }

    func testAFullDayDropsTheShareAndCountsAllFoodWater() {
        let full = FoodLog.Day(foods: [food("Pasta", kcal: 700, grams: 400, water: 250),
                                       food("Salad", kcal: 300, grams: 300, water: 270)])
        XCTAssertTrue(Repository.isCompleteFoodDay("d", food: ["d": full], marks: [:]))
        XCTAssertEqual(Repository.countedFoodWater(full, complete: true), Repository.foodWater(full), accuracy: 0.5)
        XCTAssertGreaterThan(need(foodLogged: true), need(foodLogged: false))
    }

    func testMarksDecide() {
        let small = FoodLog.Day(foods: [food("Apple", kcal: 95, grams: 180, water: 150)])
        XCTAssertTrue(Repository.isCompleteFoodDay("d", food: ["d": small], marks: ["d": true]), "marked full")
        let big = FoodLog.Day(foods: [food("Pasta", kcal: 700, grams: 400, water: 250), food("Salad", kcal: 300, grams: 300, water: 270)])
        XCTAssertFalse(Repository.isCompleteFoodDay("d", food: ["d": big], marks: ["d": false]), "marked not full")
        XCTAssertFalse(Repository.isCompleteFoodDay("d", food: ["d": big], marks: ["c": true]), "once days are marked, only marked days count")
    }
}
