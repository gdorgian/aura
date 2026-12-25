import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Where a food's numbers came from, and the tiers that decide it.
final class FoodTrustTests: XCTestCase {

    func testEachSourceSaysHowFarItCanBeTrusted() {
        XCTAssertEqual(FoodTrust.of(source: "usda"), .verified)
        XCTAssertEqual(FoodTrust.of(source: "bls"), .verified)
        XCTAssertEqual(FoodTrust.of(source: "dish"), .verified)
        XCTAssertEqual(FoodTrust.of(source: "off"), .label, "volunteers typed it from the pack")
        XCTAssertEqual(FoodTrust.of(source: "usda-branded"), .label, "the maker's label, not a measurement")
        XCTAssertEqual(FoodTrust.of(source: "label"), .label)
        XCTAssertEqual(FoodTrust.of(source: "svea"), .ai)
        XCTAssertEqual(FoodTrust.of(source: "custom"), .own)
        XCTAssertEqual(FoodTrust.of(source: "recipe"), .own, "the wearer's own meals")
        XCTAssertNil(FoodTrust.own.title)
        XCTAssertEqual(FoodTrust.ai.title, "AI estimate")
    }

    /// A branded record as the FoodData Central search returns it: per 100 g, nutrient numbers, a gram serving.
    func testABrandedRecordBecomesAProduct() throws {
        let record: [String: Any] = [
            "description": "GREEK YOGURT, PLAIN", "brandName": "ACME", "gtinUpc": "0012345678905",
            "servingSize": 170, "servingSizeUnit": "GRM", "householdServingFullText": "1 container",
            "foodNutrients": [
                ["nutrientNumber": "208", "value": 59], ["nutrientNumber": "203", "value": 10.3],
                ["nutrientNumber": "205", "value": 3.6], ["nutrientNumber": "204", "value": 0.4],
                ["nutrientNumber": "301", "value": 110], ["nutrientNumber": "318", "value": 100],
            ]]
        let c = try XCTUnwrap(UsdaBranded.candidate(record, barcode: "012345678905"))
        XCTAssertEqual(c.source, "usda-branded")
        XCTAssertEqual(c.nutrients[.energy], 59)
        XCTAssertEqual(c.nutrients[.calcium], 110)
        XCTAssertNil(c.nutrients[.vitaminA], "318 is vitamin A in IU, a different quantity")
        XCTAssertEqual(c.servings.map(\.grams), [100, 170])
        XCTAssertEqual(c.brand, "ACME")
    }

    /// A build without the secrets file leaves the setting empty or unexpanded: no key, so no lookup.
    func testABuildWithoutAKeyDoesNotLookUp() {
        XCTAssertNil(UsdaBranded.key(nil))
        XCTAssertNil(UsdaBranded.key(""))
        XCTAssertNil(UsdaBranded.key("  "))
        XCTAssertNil(UsdaBranded.key("$(USDA_FDC_API_KEY)"))
        XCTAssertEqual(UsdaBranded.key("abc123"), "abc123")
    }

    /// Svea named the food and its weight; a published food with every word takes over the numbers.
    func testANamedFoodGetsPublishedValues() async throws {
        let ai = FoodAI.Item(name: "Baklava", serving: "1 piece", grams: 80, nutrients: Nutrients([.energy: 300]))
        let unknown = FoodAI.Item(name: "Zzqx stew", serving: "1 bowl", grams: 300, nutrients: Nutrients([.energy: 400]))
        let out = await FoodAI.grounded([ai, unknown], foods: .shared)
        XCTAssertEqual(out[0].source, "dish")
        XCTAssertEqual(try XCTUnwrap(out[0].nutrients[.energy]), 440 * 0.8, accuracy: 0.5, "FNDDS baklava, 80 g")
        XCTAssertEqual(FoodTrust.of(source: out[0].source), .verified)
        XCTAssertEqual(out[1].source, "svea", "nothing published: the AI estimate stays, marked")
        XCTAssertEqual(out[1].nutrients[.energy], 400)
    }

    /// A scan's 12 or 13 digits are asked for at every length FoodData Central stores (checked live, 13 Nov 2026:
    /// "016000275287" finds nothing, "gtinUpc:00016000275287" finds Cheerios).
    func testBarcodeQueryCoversStoredLengths() {
        XCTAssertEqual(UsdaBranded.query(barcode: "016000275287"),
                       "gtinUpc:016000275287 OR gtinUpc:0016000275287 OR gtinUpc:00016000275287")
        XCTAssertEqual(UsdaBranded.query(barcode: "5201234567890"),
                       "gtinUpc:5201234567890 OR gtinUpc:05201234567890")
    }
}
