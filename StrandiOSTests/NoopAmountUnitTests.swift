import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Typing an amount: fractions read, and each unit is measured from the food's reference serving.
final class NoopAmountUnitTests: XCTestCase {
    func testFractionsAndCommasRead() {
        XCTAssertEqual(NoopAmountUnit.parse("1/2"), 0.5)
        XCTAssertEqual(NoopAmountUnit.parse("1 1/2"), 1.5)
        XCTAssertEqual(NoopAmountUnit.parse("2,5"), 2.5)
        XCTAssertEqual(NoopAmountUnit.parse("150"), 150)
        XCTAssertNil(NoopAmountUnit.parse("1/0"))
        XCTAssertNil(NoopAmountUnit.parse(""))
    }

    func testAFoodWithWeightGetsItsServingsAndMassUnits() {
        // Per 100 g, with a 120 g pot.
        let units = NoopAmountUnit.units(for: [FoodServing(label: "100 g", grams: 100), FoodServing(label: "1 pot", grams: 120)])
        XCTAssertEqual(units.map(\.label), ["1 pot", "g", "oz", "lb"])
        XCTAssertEqual(units.first { $0.label == "1 pot" }!.perUnit, 1.2, accuracy: 1e-9)
        // 1 g of a 100 g reference is 0.01 of it.
        XCTAssertEqual(units.first { $0.label == "g" }!.perUnit, 0.01, accuracy: 1e-9)
    }

    func testADrinkGetsVolumeUnitsAndAFoodWithNoWeightOnlyServings() {
        let drink = NoopAmountUnit.units(for: [FoodServing(label: "100 ml", grams: 100)])
        XCTAssertTrue(drink.map(\.label).contains("cup"))
        XCTAssertFalse(drink.map(\.label).contains("oz"))
        let plain = NoopAmountUnit.units(for: [FoodServing(label: "1 serving")])
        XCTAssertEqual(plain.map(\.label), ["1 serving"])
    }

    func testLongServingLabelsReadShort() {
        XCTAssertEqual(NoopAmountUnit(label: "1 medium", perUnit: 1, isServing: true).short, "medium")
        XCTAssertEqual(NoopAmountUnit(label: "0.5 piece bagel 1 serving", perUnit: 1, isServing: true).short, "serving")
        XCTAssertEqual(NoopAmountUnit(label: "g", perUnit: 0.01).short, "g")
    }
}
