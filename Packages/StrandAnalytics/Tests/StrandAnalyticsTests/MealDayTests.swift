import XCTest
import WhoopStore
@testable import StrandAnalytics

final class MealDayTests: XCTestCase {
    private let dishes = MealRecipes.all.map { MealDish($0) }
    private func need(eaten: MealMacros = .zero, slots: [MealSlot] = MealSlot.allCases) -> MealPlanner.Need {
        .init(target: MealMacros(kcal: 2000, protein: 100, carbs: 249, fat: 67), eaten: eaten, slots: slots, day: "2026-12-24")
    }
    private func macros(_ meal: MealDay.Meal) -> MealMacros { MealDish(MealRecipes.byId[meal.dish]!).macros * meal.servings }

    private func planned() -> MealDay {
        var day = MealDay()
        day.fit(need(), dishes: dishes, logged: [])
        return day
    }

    func testAFullDay() {
        let day = planned()
        XCTAssertTrue(day.planned)
        XCTAssertEqual(day.meals.map(\.slot), MealSlot.allCases)
    }

    /// Eaten is what the day log says: the food gone from it, the meal is to eat again.
    func testEatenFollowsTheLog() throws {
        var day = planned()
        day.meals[0].logId = "m-food-1"
        XCTAssertTrue(day.eaten(day.meals[0], logged: ["m-food-1"]))
        XCTAssertEqual(day.upcoming(left: [.breakfast, .lunch], logged: ["m-food-1"]).map(\.slot), [.lunch])
        XCTAssertFalse(day.eaten(day.meals[0], logged: []))
        XCTAssertEqual(day.upcoming(left: [.breakfast, .lunch], logged: []).map(\.slot), [.breakfast, .lunch])
    }

    /// Fitting again leaves what was eaten and what is kept in place, and plans the rest around both.
    func testFittingAgain() throws {
        var day = planned()
        day.meals[0].logId = "a"
        day.keepRest(.dinner, on: false, makes: 1)
        let breakfast = day.meals[0]
        day[.dinner] = MealDay.Meal(slot: .dinner, dish: "beef-chili", servings: 1.5, locked: true)
        // More was eaten this morning than planned.
        var had = macros(breakfast)
        had.kcal += 300; had.carbs += 60
        let left = need(eaten: had, slots: [.lunch, .dinner, .snack])
        day.fit(left, dishes: dishes, logged: ["a"])
        XCTAssertEqual(day[.breakfast], breakfast)
        XCTAssertEqual(day[.dinner]?.dish, "beef-chili")
        XCTAssertEqual(day[.dinner]?.servings, 1.5)
        XCTAssertFalse(day.meals.dropFirst().contains { $0.dish == breakfast.dish })
        let picks = day.upcoming(left: left.slots, logged: ["a"]).map(\.pick)
        XCTAssertTrue(MealPlanner.misses(left, total: MealPlanner.total(left, picks: picks, dishes: dishes)).isEmpty)
    }

    /// A diet changed at noon: a kept meal that no longer fits it goes, and nothing planned breaks it.
    func testADishNoLongerOnOfferGoes() {
        var day = planned()
        day[.dinner] = MealDay.Meal(slot: .dinner, dish: "beef-chili", servings: 1, locked: true)
        let vegan = MealDiet(avoids: [.vegan])
        let left = MealRecipes.all.filter { vegan.allows($0) }.map { MealDish($0) }
        day.fit(need(), dishes: left, logged: [])
        XCTAssertEqual(day.meals.count, 4)
        XCTAssertTrue(day.meals.allSatisfy { vegan.allows(MealRecipes.byId[$0.dish]!) })
    }

    func testSwapGoesThroughEveryDishAndStartsAgain() throws {
        var day = planned()
        let others = day.meals.filter { $0.slot != .snack }
        let snacks = dishes.filter { $0.slots.contains(.snack) }.count
        var seen: [String] = [day[.snack]!.dish]
        for _ in 1..<snacks {
            XCTAssertTrue(day.swap(.snack, need: need(), dishes: dishes, logged: []))
            seen.append(day[.snack]!.dish)
        }
        XCTAssertEqual(Set(seen).count, snacks)
        XCTAssertTrue(day.swap(.snack, need: need(), dishes: dishes, logged: []))
        XCTAssertNotEqual(day[.snack]?.dish, seen.last)
        XCTAssertEqual(day.meals.filter { $0.slot != .snack }, others)
        // Only one dish on offer: there is nothing to swap to, and the meal stays.
        var alone = MealDay(meals: [.init(slot: .lunch, dish: "tuna-beans", servings: 1)], planned: true)
        XCTAssertFalse(alone.swap(.lunch, need: need(), dishes: dishes.filter { $0.id == "tuna-beans" }, logged: []))
        XCTAssertEqual(alone[.lunch]?.dish, "tuna-beans")
    }

    func testTheRestForTomorrow() {
        var day = MealDay(meals: [.init(slot: .lunch, dish: "lentil-soup", servings: 1),
                                  .init(slot: .dinner, dish: "beef-chili", servings: 1.5)], planned: true)
        day.keepRest(.lunch, on: true, makes: 4)
        XCTAssertEqual(day[.lunch]?.rest, 1)
        day.keepRest(.dinner, on: true, makes: 4)
        XCTAssertNil(day[.lunch]?.rest)
        XCTAssertEqual(day[.dinner]?.rest, 1.5)
        day.resize(.dinner, to: 2.5, makes: 4)
        XCTAssertEqual(day[.dinner]?.rest, 1.5)
        day.resize(.dinner, to: 9, makes: 4)
        XCTAssertEqual(day[.dinner]?.servings, 2.5)
        day.keepRest(.dinner, on: false, makes: 4)
        XCTAssertNil(day[.dinner]?.rest)

        // Tomorrow starts with them as its lunch, and the rest of the day is planned around it.
        var tomorrow = MealDay()
        tomorrow.setLeftover(dish: "beef-chili", servings: 1.5)
        XCTAssertFalse(tomorrow.planned)
        tomorrow.fit(need(), dishes: dishes, logged: [])
        XCTAssertEqual(tomorrow[.lunch], MealDay.Meal(slot: .lunch, dish: "beef-chili", servings: 1.5, locked: true, leftover: true))
        XCTAssertEqual(tomorrow.meals.count, 4)
        tomorrow.setLeftover(dish: "beef-chili", servings: nil)
        XCTAssertNil(tomorrow[.lunch])
        // A lunch of the day's own is not touched.
        var own = MealDay(meals: [.init(slot: .lunch, dish: "tuna-beans", servings: 1)], planned: true)
        own.setLeftover(dish: "beef-chili", servings: 1)
        XCTAssertEqual(own[.lunch]?.dish, "tuna-beans")
    }

    func testTicksGoWhenMoreIsNeeded() {
        var day = MealDay(ticked: ["egg", "oil", "milk"])
        day.keepTicks(was: [.init(id: "egg", name: "Eggs", grams: 100), .init(id: "oil", name: "Olive oil", grams: 10)],
                      now: [.init(id: "egg", name: "Eggs", grams: 200), .init(id: "oil", name: "Olive oil", grams: 8)])
        XCTAssertEqual(day.ticked, ["oil", "milk"])
    }

    func testKeptAsJSON() throws {
        var day = planned()
        day.ticked = ["egg"]
        day.meals[1].rest = 1
        let back = try JSONDecoder().decode(MealDay.self, from: JSONEncoder().encode(day))
        XCTAssertEqual(back, day)
    }
}
