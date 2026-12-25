import XCTest
import WhoopStore
@testable import NOOP_Staging

final class MealReaderTests: XCTestCase {

    func testAHalfTypedWordIsSavedAsTheFoodItMatched() {
        XCTAssertEqual(MealReader.name(said: "sand", matched: "Sand cake"), "Sand cake")
        XCTAssertEqual(MealReader.name(said: "watermel", matched: "Watermelon, raw"), "Watermelon")
        XCTAssertEqual(MealReader.name(said: "banana", matched: "Bananas, raw"), "Banana")
        XCTAssertEqual(MealReader.name(said: "eggs", matched: "Egg, whole, boiled"), "Eggs")
        XCTAssertEqual(MealReader.name(said: "greek yogurt", matched: "Yogurt"), "Greek yogurt")
    }

    func testAMealSplitsIntoPartsWithAmounts() {
        let parts = MealReader.parts("I had 2 eggs, toast and a latte for breakfast")
        XCTAssertEqual(parts.map(\.food), ["eggs", "toast", "latte"])
        XCTAssertEqual(parts.map(\.count), [2, nil, 1])
    }

    func testGramsUnitsAndFractions() {
        let p = MealReader.parts("200g chicken breast with 1 cup rice + half an avocado & 1/2 banana")
        XCTAssertEqual(p.map(\.food), ["chicken breast", "rice", "avocado", "banana"])
        XCTAssertEqual(p[0].grams, 200)
        XCTAssertEqual(p[1].unit, "cup")
        XCTAssertEqual(p[1].count, 1)
        XCTAssertEqual(p[2].count, 0.5)
        XCTAssertEqual(p[3].count, 0.5)
        XCTAssertEqual(MealReader.parts("150 g salmon").first?.grams, 150)
        XCTAssertEqual(MealReader.parts("2 tbsp olive oil").first?.unit, "tbsp")
    }

    func testTimesAndFillerAreDropped() {
        XCTAssertEqual(MealReader.parts("lunch: pasta and salad at 13:30").map(\.food), ["pasta", "salad"])
        XCTAssertTrue(MealReader.parts("and, ,").isEmpty)
    }

    func testAReadingUsesTheTableAndSaysWhatItDidNotKnow() async {
        let r = await MealReader.read("2 eggs, 1 cup rice and a glorpnut", library: [])
        XCTAssertEqual(r.items.map(\.name), ["Eggs", "Rice"])
        XCTAssertEqual(r.unknown, ["glorpnut"])
        // Two large eggs are ~140 kcal; a cup of cooked white rice ~205.
        XCTAssertEqual(r.items[0].kcal, 143, accuracy: 25)
        XCTAssertEqual(r.items[1].kcal, 205, accuracy: 30)
        XCTAssertTrue(r.items[0].serving.contains("Egg"), "the matched food is named for checking")
    }

    func testCafeDrinksAreKnown() async {
        let r = await MealReader.read("2 eggs, toast and a latte", library: [])
        XCTAssertEqual(r.items.map(\.name), ["Eggs", "Toast", "Latte"])
        XCTAssertTrue(r.unknown.isEmpty)
        XCTAssertEqual(r.items[2].kcal, 157, accuracy: 15, "a grande 2% latte")
        XCTAssertEqual(r.items[2].nutrients[.caffeine] ?? 0, 127, accuracy: 15)
    }

    func testGramsScaleFromTheHundredGramReference() async {
        let r = await MealReader.read("200 g chicken breast", library: [])
        XCTAssertEqual(r.items.first?.grams, 200)
        XCTAssertEqual(r.items.first?.nutrients[.protein] ?? 0, 62, accuracy: 4, "roast breast is ~31 g protein per 100 g")
    }

    func testYourOwnFoodWinsWhenItsWordsMatch() async {
        let own = FoodItemRow(id: "food-mine", deviceId: "d", name: "Yiayia's moussaka", source: "custom",
                              servings: [FoodServing(label: "1 serving")], nutrients: Nutrients([.energy: 640]), createdAt: 1)
        let r = await MealReader.read("yiayia's moussaka and salad", library: [own])
        XCTAssertEqual(r.items.first?.kcal, 640)
        XCTAssertEqual(r.items.count, 2)
    }

    // MARK: Typing one food (15 Nov 2026)

    func testACountIsLoggedAsThatManyServingsOfOne() async {
        let r = await MealReader.read("2 eggs", library: [])
        let egg = try! XCTUnwrap(r.items.first)
        XCTAssertEqual(egg.servings, 2)
        let unit = try! XCTUnwrap(egg.unit)
        XCTAssertFalse(unit.hasPrefix("2 ×"), unit)
        let grams = try! XCTUnwrap(egg.grams)
        XCTAssertGreaterThan(grams, 70)
    }

    func testATypoIsFixedAgainstTheTables() async {
        let fixed = await FoodDatabase.shared.corrected("fredo espresso")
        XCTAssertEqual(fixed, "freddo espresso")
        let banana = await FoodDatabase.shared.corrected("bananna")
        XCTAssertEqual(banana, "banana")
        // A word that starts a known word is left alone.
        let half = await FoodDatabase.shared.corrected("khink")
        XCTAssertEqual(half, "khink")
        let r = await MealReader.read("fredo espresso", library: [])
        XCTAssertEqual(r.unknown, [])
        XCTAssertEqual(r.items.first?.name, "Freddo espresso")
    }

    func testOneFoodOffersTheWaysItComes() async {
        let ways = await MealReader.choices("egg", library: [])
        let labels = ways.compactMap(\.kind)
        XCTAssertGreaterThanOrEqual(ways.count, 3, "\(labels)")
        // Known gap (15 Nov 2026): the tables say nothing of how common a food is, so duck and goose eggs can
        // push fried out of the first five. Needs a commonness signal (USDA FNDDS).
        XCTExpectFailure("Needs a commonness signal", strict: false) {
            XCTAssertTrue(labels.contains { $0.lowercased().contains("fried") }, "\(labels)")
        }
        XCTAssertTrue(labels.contains { $0.lowercased().contains("boiled") }, "\(labels)")
        // A way typed first is the first choice.
        let fried = await MealReader.choices("fried egg", library: [])
        XCTAssertTrue((fried.first?.serving ?? "").lowercased().contains("fried"), fried.first?.serving ?? "")
        // More than one food: no choices.
        let two = await MealReader.choices("egg and toast", library: [])
        XCTAssertTrue(two.isEmpty)
    }

    func testAVariantReadsAsItsWay() {
        XCTAssertEqual(MealReader.variant(of: "Egg, whole, cooked, fried"), "Fried")
        XCTAssertEqual(MealReader.variant(of: "Egg, whole, raw, fresh"), "Raw")
        XCTAssertEqual(MealReader.name(variant: "Fried", of: "Egg"), "Fried egg")
        XCTAssertEqual(MealReader.name(variant: "Thigh", of: "Chicken"), "Chicken thigh")
        XCTAssertEqual(MealReader.name(variant: "Feet", of: "Chicken"), "Chicken feet")
        XCTAssertEqual(MealReader.name(variant: "Ground", of: "Beef"), "Ground beef")
        XCTAssertEqual(MealReader.name(variant: "Pepperoni", of: "Pizza"), "Pepperoni pizza")
        XCTAssertEqual(MealReader.name(variant: "Hard-boiled", of: "Eggs"), "Hard-boiled eggs")
    }

    func testKindsAreNamedByWhatSetsThemApart() async {
        // Shared table words ("broilers or fryers") never become the label, for any food.
        for (typed, want) in [("chicken", "breast"), ("chick", "breast"), ("pizza", "pepperoni"), ("egg", "hard-boiled")] {
            let kinds = await MealReader.choices(typed, library: []).compactMap(\.kind)
            XCTAssertTrue(kinds.contains { $0.lowercased().contains(want) }, "\(typed): \(kinds)")
            XCTAssertEqual(Set(kinds.map { $0.lowercased() }).count, kinds.count, "\(typed): \(kinds)")
        }
        XCTAssertEqual(MealReader.kinds(["Chicken, broilers or fryers, breast, meat only, cooked, roasted",
                                         "Chicken, broilers or fryers, thigh, meat only, cooked, roasted"], typed: ["chicken"]),
                       ["Breast", "Thigh"])
    }

    func testADishNoTableNamesIsWhatItIsMadeOf() async {
        let r = await MealReader.read("2 eggs, avocado toast and a cappuccino", library: [])
        XCTAssertEqual(r.unknown, [])
        XCTAssertEqual(r.items.map(\.name), ["Eggs", "Avocado", "Toast", "Cappuccino"])
        // A word no table knows keeps the whole part unknown, not half of it logged.
        let half = await MealReader.read("glorpnut toast", library: [])
        XCTAssertEqual(half.unknown, ["glorpnut toast"])
    }

    func testDrinksAreToldApartByWholeWords() {
        XCTAssertTrue(MealReader.isDrink(name: "Natakhtari pear lemonade", portions: []))
        XCTAssertTrue(MealReader.isDrink(name: "Orange juice", portions: []))
        XCTAssertTrue(MealReader.isDrink(name: "Beverages, coffee, brewed", portions: []))
        XCTAssertFalse(MealReader.isDrink(name: "Watermelon, raw", portions: ["1 cup, diced"]))
        XCTAssertFalse(MealReader.isDrink(name: "Teacake", portions: []))
    }
}
