#if os(iOS)
import StrandAnalytics
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// The meal planner in the app: what it asks of the planner, and what its buttons hand to the food log.
@MainActor
final class NoopMealPlanTests: XCTestCase {
    private let day = "2026-12-24"
    private func at(_ hour: Double) -> Date { NoopCycleDay.date(day)!.addingTimeInterval(hour * 3600) }

    private func targets(_ goals: NutritionGoals, weekday: Int? = nil) -> NutritionTargets {
        .make(goals: goals, burned: [], bmr24h: 1500, weightKg: 70, weekday: weekday)
    }

    private func eaten(_ id: String, hour: Double, kcal: Double, protein: Double) -> (entry: LogEntryRow, food: FoodLogRow) {
        let ts = Int(at(hour).timeIntervalSince1970)
        return (LogEntryRow(id: id, deviceId: "noop-log", item: "food", day: day, start: ts, amount: kcal, unit: "kcal", source: "sheet", note: id, createdAt: ts),
                FoodLogRow(id: id, deviceId: "noop-log", name: id, servings: 1, source: "manual",
                           nutrients: Nutrients([.energy: kcal, .protein: protein]), createdAt: ts))
    }

    private func need(_ goals: NutritionGoals, foods: [(entry: LogEntryRow, food: FoodLogRow)] = [], plan: MealDay = MealDay(),
                      hour: Double = 8, weekday: Int? = nil) -> MealPlanner.Need {
        NoopMealPlan.need(targets: targets(goals, weekday: weekday), goals: goals, food: FoodLog.Day(foods: foods), plan: plan, day: day,
                          recent: [], window: nil, now: at(hour))
    }

    /// The wearer's own goal can go under 1,200; a plan does not. A 5:2 low day is the diet plan's own.
    func testNeverPlansUnderTheFloor() {
        var goals = NutritionGoals()
        goals.calorieOverride = 900
        XCTAssertEqual(need(goals).target.kcal, 1200)
        goals = NutritionGoals()
        goals.fasting = .fiveTwo
        goals.lowDays = [2, 5]
        XCTAssertEqual(need(goals, weekday: 2).target.kcal, NutritionGoals.lowDayKcal)
    }

    func testCarbsAreALimitOnlyWhenEatingLow() {
        var goals = NutritionGoals()
        XCTAssertNil(need(goals).carbLimit)
        goals.eating = .keto
        XCTAssertEqual(need(goals).carbLimit, 30)
    }

    /// Food logged by hand stands for its meal; food the plan logged counts once, for the meal it was.
    func testWhatIsLeftAtLunch() {
        let own = need(NutritionGoals(), foods: [eaten("a", hour: 8, kcal: 450, protein: 20)], hour: 10)
        XCTAssertEqual(own.slots, [.lunch, .dinner, .snack])
        XCTAssertEqual(own.eaten.kcal, 450)

        let plan = MealDay(meals: [.init(slot: .breakfast, dish: "eggs-toast", servings: 1, logId: "a"),
                                   .init(slot: .lunch, dish: "tuna-beans", servings: 1)], planned: true)
        // The planned breakfast, eaten at eleven: lunch is still to come.
        let late = need(NutritionGoals(), foods: [eaten("a", hour: 11.2, kcal: 483, protein: 31)], plan: plan, hour: 11.3)
        XCTAssertEqual(late.slots, [.lunch, .dinner, .snack])
        XCTAssertEqual(late.eaten.protein, 31)
    }

    private func ownRecipe(_ kcal: Double, names: [String]) -> FoodItemRow {
        let parts = names.map { RecipeIngredient(name: $0, amount: "100 g", grams: 100, nutrients: Nutrients([.energy: kcal * 2 / Double(names.count), .protein: 10, .carbs: 10, .fat: 5]), source: "manual") }
        return Recipe.item(id: "r1", name: "Stew", ingredients: parts, makes: 2, createdAt: 0)
    }

    func testTheWearersOwnRecipe() throws {
        let dish = try XCTUnwrap(NoopMealDish(own: ownRecipe(500, names: ["Beef", "Carrots"])))
        XCTAssertEqual(dish.dish.slots, [.lunch, .dinner])
        XCTAssertEqual(dish.dish.makes, 2)
        XCTAssertEqual(dish.shopping(servings: 1).map(\.grams), [50, 50])
        XCTAssertEqual(dish.draft(servings: 1.5).foodId, "r1")
        XCTAssertEqual(dish.draft(servings: 1.5).kcal, 750, accuracy: 0.01)
        // Without its macros it cannot be counted, so it is not planned.
        XCTAssertNil(NoopMealDish(own: FoodItemRow(id: "x", deviceId: "d", name: "Soup", source: Recipe.source, servings: [],
                                                   nutrients: Nutrients([.energy: 300]), createdAt: 0,
                                                   ingredients: [RecipeIngredient(name: "Soup", amount: "1", nutrients: Nutrients([.energy: 300]), source: "manual")])))

        let all = [dish.id: dish]
        XCTAssertEqual(NoopMealPlan.offered(all, diet: MealDiet()).count, 1)
        XCTAssertEqual(NoopMealPlan.offered(all, diet: MealDiet(avoids: [.gluten])).count, 0)
        XCTAssertEqual(NoopMealPlan.offered(all, diet: MealDiet(avoids: [.gluten], ownFits: [dish.id])).count, 1)
        XCTAssertEqual(NoopMealPlan.offered(all, diet: MealDiet(foods: ["carrot"], ownFits: [dish.id])).count, 0)
    }

    /// What "Ate it" logs is the plan's own figure, every nutrient of it.
    func testAMealIsLoggedAsPlanned() throws {
        let recipe = try XCTUnwrap(MealRecipes.byId["beef-chili"])
        let draft = NoopMealDish(recipe).draft(servings: 1.25)
        XCTAssertEqual(draft.kcal, recipe.nutrients.kcal * 1.25, accuracy: 0.01)
        XCTAssertEqual(draft.nutrients[.iron] ?? 0, (recipe.nutrients[.iron] ?? 0) * 1.25, accuracy: 0.001)
        XCTAssertNil(draft.foodId)
        XCTAssertEqual(draft.makeup?.parts.count, recipe.parts.count)
    }

    /// A word kept as typed still leaves out Aura's recipes that name it.
    func testATypedWordLeavesAurasRecipesOut() throws {
        let dish = NoopMealDish(try XCTUnwrap(MealRecipes.byId["yogurt-strawberry"]))
        XCTAssertEqual(NoopMealPlan.offered([dish.id: dish], diet: MealDiet(words: ["strawberry"])).count, 0)
        XCTAssertEqual(NoopMealPlan.offered([dish.id: dish], diet: MealDiet(words: ["prawns"])).count, 1)
    }

    /// Typing one food of a kind finds the whole kind, so someone who cannot have milk is offered all dairy.
    func testNamingAFoodFindsItsKind() {
        let milk = NoopMealDietSheet.search("milk")
        XCTAssertTrue(milk.contains(.kind(.dairy)))
        XCTAssertTrue(milk.contains(.food("milk")))
        XCTAssertTrue(NoopMealDietSheet.search("salmon").contains(.kind(.fish)))
        XCTAssertTrue(NoopMealDietSheet.search("peanut").contains(.kind(.nuts)))
        XCTAssertTrue(NoopMealDietSheet.search("strawberry").contains(.food("strawberries")))
        XCTAssertTrue(NoopMealDietSheet.search("egg white").contains(.kind(.egg)))
        XCTAssertTrue(NoopMealDietSheet.search("tree nuts").contains(.kind(.nuts)))
        // Not known: the sheet then offers every kind, and promises nothing.
        XCTAssertEqual(NoopMealDietSheet.search("prawns"), [])
        XCTAssertEqual(NoopMealDietSheet.search("lactose"), [])
        XCTAssertEqual(NoopMealDietSheet.search("a"), [])
    }

    /// Every food, recipe and step is in the four other languages.
    func testEveryFoodAndRecipeIsTranslated() throws {
        for language in ["de", "es", "ka", "ru"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for text in MealFoods.all.map(\.name) + MealRecipes.all.flatMap({ [$0.name, $0.steps] }) {
                XCTAssertNotEqual(bundle.localizedString(forKey: text, value: "missing", table: nil), "missing", "\(language): \(text)")
            }
        }
    }

    /// The planner's values are the app's own USDA table's.
    func testValuesAreTheTables() async {
        let foods = await FoodDatabase.shared.all()
        let table = Dictionary(foods.filter { $0.source == "usda" }.map { ($0.id, $0.per100g) }, uniquingKeysWith: { a, _ in a })
        for food in MealFoods.all {
            guard let row = table[food.fdcId] else { XCTFail("\(food.id) is not in the table"); continue }
            XCTAssertEqual(food.per100g, row, food.id)
        }
    }

    func testTheCardIsOnTheNutritionPage() {
        XCTAssertTrue(NoopPageLayout.standardOrder(page: "nutrition", catalog: NoopNutritionScreen.sections).contains("meal-plan"))
        XCTAssertEqual(NoopRoute.mealPlan.act, .nutrition)
    }
}
#endif
