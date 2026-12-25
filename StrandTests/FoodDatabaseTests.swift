import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Runs against the real bundled table (`usda-foods.deflate`), so a change to the data or the ranking that
/// makes everyday words find the wrong food fails here.
final class FoodDatabaseTests: XCTestCase {

    private func top(_ q: String) async -> String {
        await FoodDatabase.shared.search(q, limit: 1).first?.name ?? "(none)"
    }

    func testMisspeltFoodsBecomeTheFoodMeant() async {
        for (typed, word) in [("bannana", "banana"), ("chikcen", "chicken"), ("mlik", "milk"), ("aple", "apple"), ("salomn", "salmon"),
                              ("quinao", "quinoa"), ("blubery", "blueberry")] {
            let fixed = await FoodDatabase.shared.corrected(typed)
            XCTAssertEqual(fixed, word, typed)
        }
    }

    func testMyFoodsForgiveASlip() async {
        func food(_ name: String, _ brand: String? = nil) -> FoodItemRow {
            FoodItemRow(id: name, deviceId: "d", name: name, brand: brand, source: "custom", servings: [], nutrients: Nutrients(), createdAt: 0)
        }
        let kept = [food("Greek yogurt", "Fage"), food("Overnight oats"), food("Coke"), food("Better oat bar")]
        for (typed, found) in [("yogrt", ["Greek yogurt"]), ("overnigth oats", ["Overnight oats"]), ("cake", []), ("butter", [])] {
            let names = await Repository.slipped(typed, in: kept).map(\.name)
            XCTAssertEqual(names, found, typed)
        }
    }

    func testTheTableLoadsWithNutrientsAndPortions() async {
        let all = await FoodDatabase.shared.all()
        XCTAssertGreaterThan(all.count, 7000)
        let egg = all.first { $0.name == "Egg, whole, raw, fresh" }
        XCTAssertNotNil(egg)
        XCTAssertEqual(egg?.per100g[.energy] ?? 0, 143, accuracy: 3)
        XCTAssertEqual(egg?.per100g[.protein] ?? 0, 12.6, accuracy: 0.5)
        XCTAssertEqual(egg?.per100g[.water] ?? 0, 76.2, accuracy: 0.5, "hydration credits water in food")
        XCTAssertTrue(egg?.portions.contains { $0.label.contains("large") } ?? false, "1 large egg is a portion")
    }

    /// BLS 4.0 sits beside USDA (2026-11-13): its foods load, in Aura's units, with total carbohydrate.
    func testTheBLSTableLoadsInAurasUnits() async {
        let all = await FoodDatabase.shared.all()
        let bls = all.filter { $0.source == "bls" }
        XCTAssertEqual(bls.count, 7140)
        XCTAssertGreaterThan(all.count - bls.count, 7000, "USDA still loads")
        let oats = try? XCTUnwrap(bls.first { $0.name == "Oat flakes" })
        XCTAssertEqual(oats?.per100g[.energy] ?? 0, 348, accuracy: 1)
        XCTAssertEqual(oats?.per100g[.carbs] ?? 0, 64.28, accuracy: 0.05, "available carbohydrate plus fibre")
        XCTAssertEqual(oats?.per100g[.vitaminB6] ?? 0, 0.098, accuracy: 0.001, "BLS gives µg; Aura stores mg")
        XCTAssertEqual(oats?.per100g[.manganese] ?? 0, 4.93, accuracy: 0.01, "BLS gives µg; Aura stores mg")
        XCTAssertNotNil(oats?.per100g[.iodine], "a mineral USDA lacks")
        XCTAssertEqual(oats?.candidate.id.hasPrefix("bls-"), true)
        XCTAssertEqual(oats?.candidate.source, "bls")
    }

    /// A European food USDA does not list is found in BLS.
    func testAEuropeanFoodIsFoundInBLS() async {
        let found = await FoodDatabase.shared.search("mettwurst", limit: 3)
        XCTAssertEqual(found.first?.source, "bls", "\(found.map(\.name))")
    }

    /// Greek dishes with published values, found in English and Greek (accents optional).
    func testDishesAreFoundInEnglishAndGreek() async {
        for (q, expect) in [("moussaka", "Moussaka"), ("μουσακας", "Moussaka"), ("Μουσακάς", "Moussaka"),
                            ("taramosalata", "Taramosalata"), ("σπανακοπιτα", "Spanakopita"), ("μπαμιες", "Bamies")] {
            let found = await FoodDatabase.shared.search(q, limit: 3)
            XCTAssertEqual(found.first?.source, "dish", "\"\(q)\" found \(found.map(\.name))")
            XCTAssertTrue(found.first?.name.hasPrefix(expect) ?? false, "\"\(q)\" found \(found.map(\.name))")
        }
    }

    /// A dish carries its source's published values: CoFID moussaka 19-507 is 140 kcal, carbohydrate 8.6 g available
    /// plus 1.9 g fibre, and vitamin A 40 µg retinol + 235 µg carotene / 12.
    func testADishCarriesItsPublishedValues() async {
        let all = await FoodDatabase.shared.all()
        let moussaka = all.first { $0.source == "dish" && $0.name == "Moussaka" }
        XCTAssertEqual(moussaka?.per100g[.energy], 140)
        XCTAssertEqual(moussaka?.per100g[.carbs] ?? 0, 10.5, accuracy: 0.001)
        XCTAssertEqual(moussaka?.per100g[.vitaminA] ?? 0, 59.583, accuracy: 0.001)
        XCTAssertEqual(moussaka?.localNames["el"], "Μουσακάς")
        let baklava = all.first { $0.source == "dish" && $0.name == "Baklava" }
        XCTAssertEqual(baklava?.portions.first { $0.label == "1 piece" }?.grams, 80, "FNDDS portions come along")
        XCTAssertEqual(all.filter { $0.source == "dish" }.count, 13)
    }

    func testEverydayWordsFindTheEverydayFood() async {
        let expect: [(String, String)] = [
            ("2 eggs", "Egg, whole"), ("banana", "Bananas, raw"), ("greek yogurt", "Yogurt, Greek, plain"),
            ("olive oil", "Oil, olive"), ("broccoli", "Broccoli, raw"), ("lentils", "Lentils"), ("butter", "Butter"),
            ("feta cheese", "Cheese, feta"), ("orange juice", "Orange juice"), ("beer", "Alcoholic beverage, beer"),
            ("milk", "Milk, whole"), ("chicken breast", "Chicken, broilers or fryers, breast"), ("rice", "Rice, white"),
            ("salmon", "Fish, salmon, Atlantic"), ("almonds", "Nuts, almonds"), ("coffee", "Beverages, coffee, brewed"),
            ("apple", "Apples, raw, with skin"), ("oats", "Oats"), ("honey", "Honey"), ("peanut butter", "Peanut butter"),
        ]
        for (q, prefix) in expect {
            let name = await top(q)
            XCTAssertTrue(name.lowercased().hasPrefix(prefix.lowercased()), "\"\(q)\" found \(name)")
        }
    }

    func testBrandsAndOddFormsSink() async {
        let steak = await top("steak")
        XCTAssertFalse(steak.contains("SUBWAY"), steak)
        let tuna = await top("tuna")
        XCTAssertFalse(tuna.contains("SUBWAY"), tuna)
        let banana = await FoodDatabase.shared.search("banana", limit: 3).map(\.name)
        XCTAssertFalse(banana.prefix(2).contains { $0.contains("dehydrated") }, "\(banana)")
    }

    func testPluralsAndNoise() {
        XCTAssertEqual(FoodDatabase.terms("2 Eggs and a slice of toast"), ["egg", "toast"])
        XCTAssertEqual(FoodDatabase.stem("berries"), "berry")
        XCTAssertEqual(FoodDatabase.stem("tomatoes"), "tomato")
        XCTAssertEqual(FoodDatabase.stem("hummus"), "hummus")
        XCTAssertEqual(FoodDatabase.stem("glass"), "glass")
    }

    func testACandidateStartsAt100gThenItsPortions() async {
        let egg = await FoodDatabase.shared.search("egg", limit: 1).first?.candidate
        XCTAssertEqual(egg?.servings.first, FoodServing(label: "100 g", grams: 100))
        XCTAssertEqual(egg?.usualServing, 1, "the first real portion is what people eat")
        XCTAssertEqual(egg?.source, "usda")
    }

    func testTheUsualPortionIsOneCountedThing() async {
        func usual(_ q: String) async -> String {
            guard let c = await FoodDatabase.shared.search(q, limit: 1).first?.candidate else { return "(none)" }
            return c.servings[c.usualServing].label.lowercased()
        }
        let egg = await usual("egg")
        XCTAssertTrue(egg.contains("large") || egg.contains("medium"), egg)
        let banana = await usual("banana")
        XCTAssertFalse(banana.contains("cup"), banana)
        let oil = await usual("olive oil")
        XCTAssertTrue(oil.contains("tbsp") || oil.contains("tablespoon"), oil)
        let milk = await usual("milk")
        XCTAssertTrue(milk.contains("cup"), milk)
    }

    func testTypedCounts() {
        XCTAssertEqual(NoopFoodSheet.leadingCount("2 eggs"), 2)
        XCTAssertEqual(NoopFoodSheet.leadingCount("half an avocado"), 0.5)
        XCTAssertEqual(NoopFoodSheet.leadingCount("1,5 cups rice"), 1.5)
        XCTAssertNil(NoopFoodSheet.leadingCount("a banana"), "one is the default, not a count")
        XCTAssertNil(NoopFoodSheet.leadingCount("pasta"))
    }

    func testSearchIsFastOnceLoaded() async {
        _ = await FoodDatabase.shared.all()
        let start = Date()
        for q in ["egg", "chicken breast", "greek yogurt", "rice", "apple"] { _ = await FoodDatabase.shared.search(q) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, "five searches over the whole table")
    }
}
