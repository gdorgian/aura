import XCTest
import WhoopStore
@testable import NOOP_Staging

@MainActor
final class FoodLogTests: XCTestCase {

    private func repo() async throws -> Repository {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        return repo
    }

    private let day = "2026-11-08"

    func testAFoodLandsOnTheDayWithItsNutrientsAndTotals() async throws {
        let repo = try await repo()
        let gyro = FoodDraft(name: " Chicken gyro ", servings: 2,
                             nutrients: Nutrients([.energy: 1058, .protein: 38.6, .carbs: 119.2, .fat: 46.6]))
        let row = await repo.addFood(gyro, day: day, start: 1_000)
        XCTAssertEqual(row?.item, FoodLog.item)
        XCTAssertEqual(row?.note, "Chicken gyro", "the name is trimmed")
        XCTAssertEqual(row?.amount, 1058)
        XCTAssertEqual(row?.unit, "kcal")
        // Macros only: energy is worked out (4/4/9) and stored, so every view agrees.
        await repo.addFood(FoodDraft(name: "Shake", nutrients: Nutrients([.protein: 25, .carbs: 5, .fat: 2])),
                           day: day, start: 2_000)
        let today = await repo.foodDay(day)
        XCTAssertEqual(today.foods.map(\.food.name), ["Chicken gyro", "Shake"])
        XCTAssertEqual(today.foods[1].food.nutrients[.energy], 138)
        XCTAssertEqual(today.kcal, 1196, accuracy: 1e-9)
        XCTAssertEqual(today.total[.protein]!, 63.6, accuracy: 1e-9)
        let other = await repo.foodDay("2026-11-07")
        XCTAssertTrue(other.isEmpty)
    }

    func testDeletingTheTimelineRowTakesItsNutrientsWithIt() async throws {
        let repo = try await repo()
        let added = await repo.addFood(FoodDraft(name: "Apple", nutrients: Nutrients([.energy: 95])), day: day, start: 1_000)
        let row = try XCTUnwrap(added)
        let deleted = await repo.deleteLogEntry(row)
        XCTAssertTrue(deleted)
        let food = await repo.food(for: row)
        XCTAssertNil(food)
        let today = await repo.foodDay(day)
        XCTAssertTrue(today.isEmpty)
    }

    /// The Timeline's Undo: the food read before the delete and written back returns with its water.
    func testUndoAfterDeletingAFoodReturnsItsWater() async throws {
        let repo = try await repo()
        let added = await repo.addFood(FoodDraft(name: "Soup", nutrients: Nutrients([.energy: 120, .water: 300])),
                                       day: day, start: 1_000)
        let row = try XCTUnwrap(added)
        let kept = await repo.food(for: row)
        let food = try XCTUnwrap(kept)
        let before = Repository.foodWater(await repo.foodDay(day))
        XCTAssertGreaterThan(before, 0)
        _ = await repo.deleteLogEntry(row)
        await repo.updateFood(row, food: food)
        let back = await repo.foodDay(day)
        XCTAssertEqual(back.foods.map(\.food.name), ["Soup"])
        XCTAssertEqual(Repository.foodWater(back), before, accuracy: 1e-9)
    }

    func testEditingKcalOnTheTimelineScalesEverythingAndRenames() async throws {
        let repo = try await repo()
        let added = await repo.addFood(
            FoodDraft(name: "Rice", servings: 1, grams: 150, nutrients: Nutrients([.energy: 200, .carbs: 44])),
            day: day, start: 1_000)
        let row = try XCTUnwrap(added)
        await repo.updateLogEntry(row, start: 1_000, end: nil, amount: 300, note: "Rice, large")
        let foodMaybe = await repo.food(for: row)
        let food = try XCTUnwrap(foodMaybe)
        XCTAssertEqual(food.name, "Rice, large")
        XCTAssertEqual(food.nutrients[.carbs]!, 66, accuracy: 1e-9)
        XCTAssertEqual(food.servings, 1.5, accuracy: 1e-9)
        XCTAssertEqual(food.grams!, 225, accuracy: 1e-9)
    }

    func testCopyingAFoodToAnotherDayCopiesWhatItHeld() async throws {
        let repo = try await repo()
        let added = await repo.addFood(FoodDraft(name: "Oats", nutrients: Nutrients([.energy: 300, .fiber: 8])),
                                       day: day, start: 1_000)
        let row = try XCTUnwrap(added)
        await repo.copyLogEntry(row, to: "2026-11-09", start: 90_000)
        let copied = await repo.foodDay("2026-11-09")
        XCTAssertEqual(copied.foods.first?.food.nutrients[.fiber], 8)
        XCTAssertNotEqual(copied.foods.first?.entry.id, row.id)
    }

    func testSeveralFoodsSaveAsOneMeal() async throws {
        let repo = try await repo()
        let a = FoodLogRow(id: "a", deviceId: "d", name: "Eggs", grams: 120, source: "manual",
                           nutrients: Nutrients([.energy: 180, .protein: 13]), createdAt: 1)
        let b = FoodLogRow(id: "b", deviceId: "d", name: "Toast", grams: 30, source: "manual",
                           nutrients: Nutrients([.energy: 80, .protein: 3, .fiber: 2]), createdAt: 2)
        let meal = await repo.saveMeal(name: " Breakfast ", foods: [a, b])
        XCTAssertEqual(meal?.name, "Breakfast")
        XCTAssertEqual(meal?.nutrients.kcal, 260)
        XCTAssertEqual(meal?.nutrients[.protein], 16)
        XCTAssertEqual(meal?.servings.first, FoodServing(label: "1 recipe", grams: 150))
        XCTAssertEqual(meal?.favorite, true)
        let library = await repo.foodLibrary()
        XCTAssertEqual(library.first?.name, "Breakfast", "a saved meal leads the library")
        let none = await repo.saveMeal(name: "  ", foods: [a])
        XCTAssertNil(none, "a meal needs a name")
    }

    func testFoodTotalsReadAsKcalOnTheTimeline() {
        let rows = [
            LogEntryRow(id: "a", deviceId: "d", item: FoodLog.item, day: day, start: 1, amount: 529, unit: "kcal",
                        source: "sheet", note: "Gyro", createdAt: 1),
            LogEntryRow(id: "b", deviceId: "d", item: FoodLog.item, day: day, start: 2, amount: 529, unit: "kcal",
                        source: "sheet", note: "Fries", createdAt: 2),
        ]
        XCTAssertEqual(LogTimeline.totals(rows).first?.value, "\(1058.formatted()) kcal")
    }

    func testALoggedFoodTeachesTheMealTileNotASecondOne() {
        let rows = (0..<6).map { i in
            LogEntryRow(id: "f\(i)", deviceId: "d", item: FoodLog.item, day: day, start: 1_000 + i, amount: 300,
                        unit: "kcal", source: "sheet", note: "Food \(i)", createdAt: 1_000 + i)
        }
        let usuals = LogTimeline.usuals(history: rows, minute: 12 * 60, weekday: 2)
        XCTAssertTrue(usuals.contains("meal"))
        XCTAssertFalse(usuals.contains(FoodLog.item))
    }

    func testMealNamesFollowTheClock() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ hour: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: hour))! }
        XCTAssertEqual(FoodLog.mealName(at: at(8), calendar: cal), "Breakfast")
        XCTAssertEqual(FoodLog.mealName(at: at(13), calendar: cal), "Lunch")
        XCTAssertEqual(FoodLog.mealName(at: at(16), calendar: cal), "Snack")
        XCTAssertEqual(FoodLog.mealName(at: at(19), calendar: cal), "Dinner")
        XCTAssertEqual(FoodLog.mealName(at: at(23), calendar: cal), "Snack")
    }
}
