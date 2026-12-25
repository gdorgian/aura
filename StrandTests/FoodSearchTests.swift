import XCTest
import WhoopStore
@testable import NOOP_Staging

final class FoodSearchTests: XCTestCase {

    /// The shape Open Food Facts returned for a real product (8 Nov 2026), trimmed.
    private let cola: [String: Any] = [
        "code": "5449000000996", "product_name": "Coca-Cola Original", "brands": "Coca-Cola, The Coca-Cola Company",
        "serving_size": "1 portion (330 ml)", "serving_quantity": 330, "serving_quantity_unit": "ml",
        "nutriments": ["energy-kcal_100g": 42.4, "proteins_100g": 0, "carbohydrates_100g": 10.6,
                       "sugars_100g": 10.6, "fat_100g": 0, "salt_100g": 0.0, "sodium_100g": 0],
    ]

    func testAProductReadsPer100WithItsOwnPortion() throws {
        let c = try XCTUnwrap(OpenFoodFacts.candidate(cola))
        XCTAssertEqual(c.name, "Coca-Cola Original")
        XCTAssertEqual(c.brand, "Coca-Cola", "the first brand")
        XCTAssertEqual(c.barcode, "5449000000996")
        XCTAssertEqual(c.servings.map(\.label), ["100 ml", "1 portion (330 ml)"])
        XCTAssertEqual(c.servings[1].grams, 330)
        XCTAssertEqual(c.usualServing, 1, "the label's own portion is what people drink")
        XCTAssertEqual(c.nutrients[.energy]!, 42.4, accuracy: 1e-9)
        XCTAssertEqual(c.nutrients[.sugar]!, 10.6, accuracy: 1e-9)
    }

    func testMassesBecomeMilligramsAndMicrogramsAndSaltBecomesSodium() {
        let n = OpenFoodFacts.nutrients(["energy-kj_100g": 418.4, "salt_100g": 1.25, "calcium_100g": 0.12,
                                         "vitamin-d_100g": 0.0000025, "fiber_100g": "3,5"])
        XCTAssertEqual(n[.energy]!, 100, accuracy: 1e-9, "kJ when there is no kcal")
        XCTAssertEqual(n[.sodium]!, 500, accuracy: 1e-9, "1.25 g salt is 500 mg sodium")
        XCTAssertEqual(n[.calcium]!, 120, accuracy: 1e-9)
        XCTAssertEqual(n[.vitaminD]!, 2.5, accuracy: 1e-9)
        XCTAssertEqual(n[.fiber]!, 3.5, accuracy: 1e-9, "a comma decimal still reads")
        XCTAssertNil(n[.protein], "missing is unknown, not zero")
    }

    /// The product's NOVA group comes as a number or as text; anything outside 1 to 4 is not one. It follows the food
    /// into the log and into a recipe.
    func testNovaGroupIsKeptWithTheFood() throws {
        func made(_ nova: Any?) -> FoodCandidate? {
            var p: [String: Any] = ["code": "1", "product_name": "Shake", "nutriments": ["energy-kcal_100g": 60]]
            p["nova_group"] = nova
            return OpenFoodFacts.candidate(p)
        }
        XCTAssertEqual(made(4)?.makeup?.nova, 4)
        XCTAssertEqual(made("3")?.makeup?.nova, 3)
        XCTAssertNil(made(nil)?.makeup)
        XCTAssertNil(made("unknown")?.makeup)
        XCTAssertNil(made(9)?.makeup)
        let shake = try XCTUnwrap(made(4))
        XCTAssertEqual(MealReader.item(for: MealReader.Part(food: "shake"), candidate: shake).madeOf?.nova, 4)
        XCTAssertEqual(FoodCandidate(shake.item(deviceId: "d", now: 1)).makeup?.nova, 4)
        let recipe = Recipe.item(id: "r", name: "Breakfast", ingredients: [Recipe.ingredient(shake)], makes: 1, createdAt: 1)
        XCTAssertEqual(FoodCandidate(recipe).makeup?.parts.first?.nova, 4)
    }

    func testProductsWithoutANameOrEnergyAreLeftOut() {
        XCTAssertNil(OpenFoodFacts.candidate(["product_name": "", "nutriments": ["energy-kcal_100g": 10]]))
        XCTAssertNil(OpenFoodFacts.candidate(["product_name": "Mystery", "nutriments": ["salt_100g": 1]]))
        XCTAssertNotNil(OpenFoodFacts.candidate(["product_name": "Shake", "nutriments": ["proteins_100g": 10]]),
                        "macros alone are enough: energy follows from them")
    }

    func testPlainWaterWithoutNumbersIsZeroKcal() throws {
        // Real Open Food Facts entries: Zagori with no figures at all, a mineral water with only salt.
        let zagori: [String: Any] = ["code": "5201627260357", "product_name": "Zagori", "brands": "zagori", "quantity": "0,5 l",
                                     "categories_tags": ["en:beverages", "en:waters", "en:spring-waters"]]
        let water = try XCTUnwrap(OpenFoodFacts.candidate(zagori))
        XCTAssertEqual(water.kcalPerReference, 0)
        XCTAssertEqual(water.servings.first?.label, "100 ml", "water is measured in ml")
        let salty: [String: Any] = ["product_name": "Still Mineral Water", "nutriments": ["salt_100g": 0.01],
                                    "categories_tags": ["en:waters", "en:mineral-waters"]]
        XCTAssertEqual(try XCTUnwrap(OpenFoodFacts.candidate(salty)).kcalPerReference, 0)
        let flavoured: [String: Any] = ["product_name": "Lemon water", "categories_tags": ["en:waters", "en:spring-waters", "en:flavoured-waters"]]
        XCTAssertNil(OpenFoodFacts.candidate(flavoured), "a flavoured water needs its own numbers")
        let apple: [String: Any] = ["product_name": "Sparkling apple", "categories_tags": ["en:waters"]]
        XCTAssertNil(OpenFoodFacts.candidate(apple), "a bare waters tag is not enough")
        XCTAssertNotNil(OpenFoodFacts.hint(apple), "but its name still comes back")
    }

    func testANamedProductWithoutNumbersStillGivesItsName() throws {
        let p: [String: Any] = ["product_name": "Protein bar", "brands": "Acme, Other",
                                "image_front_small_url": "https://images.openproductsfacts.org/a.jpg"]
        XCTAssertNil(OpenFoodFacts.candidate(p))
        let hint = try XCTUnwrap(OpenFoodFacts.hint(p))
        XCTAssertEqual(hint.name, "Protein bar")
        XCTAssertEqual(hint.brand, "Acme")
        XCTAssertNotNil(hint.imageURL, "Open Products Facts pictures are allowed")
        XCTAssertNil(OpenFoodFacts.hint(["product_name": " "]))
    }

    func testTheSameProductTwiceShowsOnce() throws {
        let a = try XCTUnwrap(OpenFoodFacts.candidate(cola))
        var b = a
        b.id = "off-other"
        b.brand = "COCA-COLA"
        var zero = a
        zero.id = "off-zero"
        zero.nutrients = Nutrients([.energy: 0.2])
        XCTAssertEqual(OpenFoodFacts.dedupe([a, b, zero]).map(\.id), [a.id, zero.id])
    }

    func testServingLabelsReadCleanly() {
        XCTAssertEqual(OpenFoodFacts.cleanServing("30g"), "30 g")
        XCTAssertEqual(OpenFoodFacts.cleanServing("250 ml"), "250 ml")
        XCTAssertEqual(OpenFoodFacts.cleanServing("1 bar (45 g)"), "1 bar (45 g)")
        XCTAssertEqual(OpenFoodFacts.cleanServing("  "), "1 serving")
    }

    @MainActor
    func testTheLibraryIsSearchedByEveryWordAndScannedCodesStayKnown() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let item = try XCTUnwrap(OpenFoodFacts.candidate(cola)).item(deviceId: LogBook.deviceId, now: 1)
        await repo.saveFoodItem(item)
        let hits = await repo.libraryMatches("cola orig")
        XCTAssertEqual(hits.map(\.name), ["Coca-Cola Original"])
        let none = await repo.libraryMatches("cola zero")
        XCTAssertTrue(none.isEmpty)
        let scanned = await repo.lookUpBarcode("5449000000996")
        XCTAssertEqual(scanned?.name, "Coca-Cola Original", "found in the library, without the network")
    }
}
