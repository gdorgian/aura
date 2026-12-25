import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Someone with an allergy reads these marks, so each is checked twice: against the words of USDA's own name for
/// the food, and recipe by recipe.
final class MealRecipesTests: XCTestCase {

    func testEveryAmountReadsAndEveryFoodIsUsed() {
        XCTAssertGreaterThanOrEqual(MealRecipes.all.count, 40)
        XCTAssertEqual(Set(MealRecipes.all.map(\.id)).count, MealRecipes.all.count)
        XCTAssertEqual(Set(MealRecipes.all.map(\.name)).count, MealRecipes.all.count)
        for recipe in MealRecipes.all {
            XCTAssertFalse(recipe.parts.isEmpty, recipe.id)
            XCTAssertFalse(recipe.slots.isEmpty, recipe.id)
            XCTAssertFalse(recipe.steps.isEmpty, recipe.id)
            XCTAssertEqual(Set(recipe.parts.map(\.food.id)).count, recipe.parts.count, "\(recipe.id) names a food twice")
            XCTAssertTrue(recipe.parts.allSatisfy { $0.grams > 0 }, recipe.id)
        }
        // A food id that does not read is dropped by `parts`, so a food nobody uses is a typing mistake.
        let used = Set(MealRecipes.all.flatMap { $0.parts.map(\.food.id) })
        XCTAssertEqual(used, Set(MealFoods.all.map(\.id)))
        XCTAssertEqual(MealRecipes.all.reduce(0) { $0 + $1.parts.count }, 272)
    }

    /// Every food has USDA's energy and macros. Fibre is blank only where USDA has none (tempeh).
    func testEveryFoodHasItsValues() {
        XCTAssertEqual(MealFoods.values.count, MealFoods.all.count)
        for food in MealFoods.all {
            for n in [Nutrient.energy, .protein, .carbs, .fat] { XCTAssertNotNil(food.per100g[n], "\(food.id) \(n)") }
            if food.id != "tempeh" { XCTAssertNotNil(food.per100g[.fiber], food.id) }
        }
    }

    /// The totals come from the ingredients: one added up here by hand from USDA's values.
    func testTotalsAreTheIngredients() throws {
        // 182 g of apple (52 kcal, 0.26 g protein) and 20 g of peanut butter (598 kcal, 22.2 g).
        let snack = try XCTUnwrap(MealRecipes.byId["apple-peanut"]).nutrients
        XCTAssertEqual(snack.kcal, 214.2, accuracy: 0.1)
        XCTAssertEqual(snack[.protein] ?? 0, 4.9, accuracy: 0.05)
        // A pot is split into its servings.
        let chili = try XCTUnwrap(MealRecipes.byId["beef-chili"])
        XCTAssertEqual(chili.makes, 4)
        let pot = chili.parts.reduce(0) { $0 + ($1.food.per100g[.energy] ?? 0) * $1.grams / 100 }
        XCTAssertEqual(chili.nutrients.kcal, pot / 4, accuracy: 0.01)
        for recipe in MealRecipes.all {
            let snackOnly = recipe.slots == [.snack]
            XCTAssertTrue((snackOnly ? 150...330 : 350...700).contains(recipe.nutrients.kcal), "\(recipe.id) \(recipe.nutrients.kcal)")
        }
    }

    /// USDA's name for a food gives away what it is; the mark must agree, both ways.
    func testMarksAgreeWithUSDAsNames() {
        let words: [(MealMark, [String])] = [
            (.meat, ["chicken", "turkey", "beef", "pork"]),
            (.pork, ["pork"]),
            (.fish, ["fish,"]),
            (.shellfish, ["crustaceans"]),
            (.egg, ["egg, "]),
            (.dairy, ["milk, reduced", "cheese", "yogurt", "butter, without"]),
            (.gluten, ["wheat", "oats", "pasta", "bread"]),
            (.nuts, ["nuts,", "peanut"]),
            (.soy, ["soy", "tofu", "tempeh", "edamame"]),
            (.sesame, ["sesame"]),
            (.honey, ["honey"]),
        ]
        XCTAssertEqual(Set(words.map(\.0)), Set(MealMark.allCases))
        // Buckwheat is no wheat, and holds no gluten.
        let exceptions: [MealMark: Set<String>] = [.gluten: ["buckwheat"]]
        for food in MealFoods.all {
            let usda = (MealFoods.values[food.fdcId]?.name ?? "").lowercased()
            XCTAssertFalse(usda.isEmpty, food.id)
            for (mark, signs) in words where !(exceptions[mark]?.contains(food.id) ?? false) {
                XCTAssertEqual(food.holds.contains(mark), signs.contains { usda.contains($0) }, "\(food.id) \(mark): \(usda)")
            }
        }
    }

    /// Each recipe's marks, written down by reading it.
    func testEveryRecipesMarks() {
        let expected: [String: Set<MealMark>] = [
            "oats-banana": [.dairy, .gluten, .nuts],
            "yogurt-bowl": [.dairy, .gluten, .honey],
            "eggs-toast": [.dairy, .egg, .gluten],
            "spinach-omelette": [.dairy, .egg],
            "tofu-scramble": [.soy],
            "avocado-eggs": [.egg, .gluten],
            "cottage-apple": [.dairy, .nuts],
            "overnight-oats": [.gluten, .soy],
            "cocoa-oats": [.gluten, .soy],
            "buckwheat-berries": [.soy],
            "sweet-potato-eggs": [.egg],
            "bean-toast": [.gluten],
            "chicken-rice": [.meat],
            "tuna-beans": [.fish],
            "lentil-soup": [],
            "chickpea-quinoa": [],
            "turkey-pita": [.dairy, .gluten, .meat],
            "chicken-avocado": [.meat],
            "beef-chili": [.meat],
            "salmon-potatoes": [.fish],
            "beef-pasta": [.gluten, .meat],
            "tofu-stir-fry": [.gluten, .soy],
            "cod-lentils": [.fish],
            "shrimp-rice": [.egg, .shellfish],
            "pork-sweet-potato": [.meat, .pork],
            "chickpea-curry": [],
            "red-lentil-dal": [],
            "bean-tacos": [],
            "tempeh-quinoa": [.sesame, .soy],
            "turkey-zucchini": [.dairy, .meat],
            "salmon-broccoli": [.fish],
            "lentil-pasta": [.gluten],
            "potato-cottage": [.dairy],
            "tofu-greens": [.sesame, .soy],
            "feta-chickpeas": [.dairy],
            "eggs-tomato": [.dairy, .egg],
            "apple-peanut": [.nuts],
            "yogurt-strawberry": [.dairy],
            "soy-shake": [.soy],
            "edamame": [.soy],
            "hummus-carrots": [.sesame],
            "almonds-orange": [.nuts],
            "cottage-cucumber": [.dairy],
            "eggs-tomatoes": [.egg],
            "pear-seeds": [],
            "rice-cakes": [.nuts],
        ]
        XCTAssertEqual(Set(expected.keys), Set(MealRecipes.all.map(\.id)))
        for recipe in MealRecipes.all { XCTAssertEqual(recipe.holds, expected[recipe.id], recipe.id) }
    }

    /// Each way of eating leaves out what its name says, and still has something for every meal.
    func testWhatEachChoiceLeavesOut() {
        let never: [MealAvoid: [String]] = [
            .vegetarian: ["chicken", "turkey", "beef", "pork", "salmon", "cod", "tuna", "shrimp"],
            .vegan: ["chicken", "turkey", "beef", "pork", "salmon", "cod", "tuna", "shrimp", "egg", "milk", "greekYogurt",
                     "cottage", "feta", "mozzarella", "butter", "honey"],
            .gluten: ["oats", "wholeBread", "pita", "pasta", "soySauce"],
            .dairy: ["milk", "greekYogurt", "cottage", "feta", "mozzarella", "butter"],
            .nuts: ["almonds", "walnuts", "peanutButter"],
            .pork: ["pork"],
        ]
        for avoid in MealAvoid.allCases {
            let left = MealRecipes.all.filter { MealDiet(avoids: [avoid]).allows($0) }
            for food in never[avoid] ?? [] {
                XCTAssertNotNil(MealFoods.byId[food], food)
                XCTAssertFalse(left.contains { $0.parts.contains { $0.food.id == food } }, "\(avoid) \(food)")
            }
        }
        let all = MealRecipes.all.filter { MealDiet(avoids: MealAvoid.allCases).allows($0) }
        for slot in MealSlot.allCases { XCTAssertGreaterThanOrEqual(all.filter { $0.slots.contains(slot) }.count, 2, "\(slot)") }
    }

    func testNamedFoodsAndKinds() {
        let noFish = MealRecipes.all.filter { MealDiet(kinds: [.fish]).allows($0) }
        XCTAssertFalse(noFish.contains { ["salmon-potatoes", "tuna-beans", "cod-lentils"].contains($0.id) })
        let noAvocado = MealRecipes.all.filter { MealDiet(foods: ["avocado"]).allows($0) }
        XCTAssertEqual(MealRecipes.all.count - noAvocado.count, 4)
    }

    /// The wearer's own recipes have only names: with something left out, they need the wearer's word.
    func testOwnRecipes() {
        let names = ["Granny's stew", "Beef", "Käse"]
        XCTAssertTrue(MealDiet().allowsOwn(id: "a", names: names, foodNames: []))
        XCTAssertFalse(MealDiet(ownOff: ["a"]).allowsOwn(id: "a", names: names, foodNames: []))
        XCTAssertFalse(MealDiet(avoids: [.gluten]).allowsOwn(id: "a", names: names, foodNames: []))
        XCTAssertTrue(MealDiet(avoids: [.gluten], ownFits: ["a"]).allowsOwn(id: "a", names: names, foodNames: []))
        // A word left out is never let through, whatever was said, with or without its accents.
        XCTAssertFalse(MealDiet(words: ["kase"], ownFits: ["a"]).allowsOwn(id: "a", names: names, foodNames: []))
        XCTAssertFalse(MealDiet(foods: ["banana"], ownFits: ["a"]).allowsOwn(id: "a", names: ["Banana smoothie"], foodNames: []))
        XCTAssertFalse(MealDiet(foods: ["egg"], ownFits: ["a"]).allowsOwn(id: "a", names: ["Egg"], foodNames: []))
        // Only a word's beginning counts for three letters or fewer.
        XCTAssertTrue(MealDiet(foods: ["egg"], ownFits: ["a"]).allowsOwn(id: "a", names: ["Veggie burger"], foodNames: []))
        // An empty word matches nothing rather than everything.
        XCTAssertTrue(MealDiet(words: [" "], ownFits: ["a"]).allowsOwn(id: "a", names: names, foodNames: []))

        var diet = MealDiet(avoids: [.gluten, .nuts], ownFits: ["a"])
        diet.changed(from: MealDiet(avoids: [.gluten], ownFits: ["a"]))
        XCTAssertEqual(diet.ownFits, [])
        diet = MealDiet(avoids: [.gluten], ownFits: ["a", "b"])
        diet.changed(from: MealDiet(avoids: [.gluten], ownFits: ["a"]))
        XCTAssertEqual(diet.ownFits, ["a", "b"])
    }

    func testShoppingAddsUpTheDay() throws {
        let omelette = try XCTUnwrap(MealRecipes.byId["spinach-omelette"])
        let soup = try XCTUnwrap(MealRecipes.byId["lentil-soup"])
        // One serving of the soup today and one kept for tomorrow: half the pot.
        let list = MealShopping.list([MealShopping.items(omelette, servings: 1.5), MealShopping.items(soup, servings: 2),
                                      [MealShopItem(id: "own-flour", name: "Flour", grams: nil, amounts: ["1 cup"])]])
        XCTAssertEqual(Set(list.map(\.id)).count, list.count)
        let egg = try XCTUnwrap(list.first { $0.id == "egg" })
        XCTAssertEqual(egg.grams ?? 0, 225, accuracy: 0.01)
        XCTAssertEqual(egg.pieces, 5)
        XCTAssertEqual(try XCTUnwrap(list.first { $0.id == "oil" }?.grams), 7.5 + 15, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(list.first { $0.id == "lentils" }?.grams), 180, accuracy: 0.01)
        XCTAssertNil(list.last?.grams)
    }

    /// A typed word finds a food whatever its ending, in any of the app's languages.
    func testATypedWordFindsTheFood() {
        for (typed, name) in [("strawberry", "Strawberries, frozen"), ("Blueberry", "Blueberries, frozen"), ("egg white", "Eggs"),
                              ("tomato", "Canned tomatoes"), ("яйцо", "Яйца"), ("креветка", "Креветки, сырые"), ("Ei", "Eier"),
                              ("Nuss", "Nüsse und Erdnüsse"), ("nuez", "Nueces"), ("კვერცხი", "კვერცხი")] {
            XCTAssertTrue(MealDiet.names(typed, in: name), typed)
        }
        XCTAssertFalse(MealDiet.names("ham", in: "Champignons"))
        XCTAssertFalse(MealDiet.names("prawns", in: "Shrimp, raw"))
        XCTAssertFalse(MealDiet.names("", in: "Eggs"))
        XCTAssertFalse(MealDiet.names("  -", in: "Eggs"))
    }

    /// A word kept as typed still holds for Aura's own recipes, by their names here and in the wearer's language.
    func testATypedWordLeavesRecipesOut() throws {
        let recipe = try XCTUnwrap(MealRecipes.byId["yogurt-strawberry"])
        XCTAssertFalse(MealDiet(words: ["strawberry"]).allows(recipe))
        XCTAssertFalse(MealDiet(words: ["клубника"]).allows(recipe, names: ["Клубника, замороженная"]))
        XCTAssertTrue(MealDiet(words: ["prawns"]).allows(recipe))
    }
}
