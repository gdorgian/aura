import XCTest
import WhoopStore
@testable import NOOP_Staging

/// A recipe from its ingredients: summed, split into the servings it makes, and read back the same way.
final class RecipeTests: XCTestCase {
    private let banana = RecipeIngredient(name: "Banana", amount: "2 bananas", grams: 236,
                                          nutrients: Nutrients([.energy: 210, .protein: 2.6, .carbs: 54, .fat: 0.8]), source: "usda")
    private let oats = RecipeIngredient(name: "Oats", amount: "40 g", grams: 40,
                                        nutrients: Nutrients([.energy: 150, .protein: 5, .carbs: 27, .fat: 2.6]), source: "usda")

    func testOneServingHoldsTheWholeRecipe() {
        let item = Recipe.item(id: "r", name: " Protein shake ", ingredients: [banana, oats], makes: 1, createdAt: 0)
        XCTAssertEqual(item.name, "Protein shake")
        XCTAssertEqual(item.source, Recipe.source)
        XCTAssertEqual(item.nutrients[.energy]!, 360, accuracy: 1e-9)
        XCTAssertEqual(item.servings.first?.grams ?? 0, 276, accuracy: 1e-9)
        XCTAssertEqual(Recipe.makes(item), 1)
    }

    func testABatchSplitsIntoServingsAndReadsBack() {
        let item = Recipe.item(id: "r", name: "Overnight oats", ingredients: [banana, oats], makes: 4, createdAt: 0)
        XCTAssertEqual(item.nutrients[.energy]!, 90, accuracy: 1e-9)
        XCTAssertEqual(item.servings.first?.grams ?? 0, 69, accuracy: 1e-9)
        XCTAssertEqual(Recipe.makes(item), 4)
    }

    func testUnknownWeightStaysUnknown() {
        var honey = oats
        honey.grams = nil
        XCTAssertNil(Recipe.grams([banana, honey]))
    }

    func testAmountSaysHowManyWhenMoreThanOne() {
        XCTAssertEqual(Recipe.amount(serving: "1 cup", count: 1), "1 cup")
        XCTAssertEqual(Recipe.amount(serving: "1 cup", count: 1.5), "1.5 × 1 cup")
    }

    func testChangingTheAmountScalesNumbersAndWeight() {
        let banana = RecipeIngredient(name: "Banana", amount: "2 × 1 medium", grams: 236,
                                      nutrients: Nutrients([.energy: 210, .carbs: 54]), source: "usda", serving: "1 medium", count: 2)
        let three = Recipe.scaled(banana, to: 3)
        XCTAssertEqual(three.nutrients[.energy]!, 315, accuracy: 1e-9)
        XCTAssertEqual(three.grams ?? 0, 354, accuracy: 1e-9)
        XCTAssertEqual(three.amount, "3 × 1 medium")
        XCTAssertEqual(Recipe.scaled(banana, to: 1).amount, "1 medium")
    }

    func testAFoundFoodEntersAtItsUsualServing() {
        // Per 100 g with a 120 g portion: the portion's numbers, one of it.
        let yogurt = FoodCandidate(id: "off-1", name: "Yogurt", source: "off",
                                   servings: [FoodServing(label: "100 g", grams: 100), FoodServing(label: "1 pot", grams: 120)],
                                   nutrients: Nutrients([.energy: 60, .protein: 10]))
        let ing = Recipe.ingredient(yogurt)
        XCTAssertEqual(ing.amount, "1 pot")
        XCTAssertEqual(ing.grams ?? 0, 120, accuracy: 1e-9)
        XCTAssertEqual(ing.nutrients[.energy]!, 72, accuracy: 1e-9)
        XCTAssertEqual(ing.count, 1)
    }

    func testCookedWeightSetsTheServingWeightAndReadsBack() {
        let item = Recipe.item(id: "r", name: "Stew", ingredients: [banana, oats], makes: 2, createdAt: 0, totalGrams: 200)
        XCTAssertEqual(item.servings.first?.grams ?? 0, 100, accuracy: 1e-9)
        XCTAssertEqual(Recipe.setWeight(item) ?? 0, 200, accuracy: 1e-9)
        XCTAssertNil(Recipe.setWeight(Recipe.item(id: "r", name: "Stew", ingredients: [banana, oats], makes: 2, createdAt: 0)))
    }

    func testADescribedServingGivesItsWeight() {
        XCTAssertEqual(Recipe.grams(in: "40 g"), 40)
        XCTAssertEqual(Recipe.grams(in: "1 cup (240 ml)"), 240)
        XCTAssertEqual(Recipe.grams(in: "2,5 grams"), 2.5)
        XCTAssertNil(Recipe.grams(in: "2 bananas"))
    }
}
