import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Filling what a scanned product's label leaves out, against the real bundled tables (2026-11-13).
final class NutrientFillTests: XCTestCase {

    /// A typical rolled-oats label per 100 g: energy, the macros, sugar, fibre and salt, nothing else.
    private func oats(grams: Double? = 100, name: String = "Rolled oats") -> FoodCandidate {
        FoodCandidate(id: "off-1", name: name, barcode: "1", source: "off",
                      servings: [FoodServing(label: "100 g", grams: grams)],
                      nutrients: Nutrients([.energy: 372, .protein: 13.5, .carbs: 58.7, .fat: 7, .sugar: 1.1,
                                            .fiber: 10, .sodium: 4]))
    }

    func testOatsBorrowWhatTheLabelLeavesOut() async throws {
        let foods = await FoodDatabase.shared.all()
        let product = oats()
        let filled = NutrientFill.filled(product, foods: foods)
        let estimate = try XCTUnwrap(filled.estimate, "a close oat food exists")
        XCTAssertTrue(estimate.from.lowercased().contains("oat"), estimate.from)
        XCTAssertTrue(estimate.nutrients.contains(.iron))
        XCTAssertTrue(estimate.nutrients.contains(.magnesium))
        XCTAssertNotNil(filled.nutrients[.iron])
        for n in [Nutrient.energy, .protein, .carbs, .fat, .sugar, .fiber, .sodium] {
            XCTAssertEqual(filled.nutrients[n], product.nutrients[n], "\(n) is the label's own and stays")
            XCTAssertFalse(estimate.nutrients.contains(n))
        }
    }

    /// Values are scaled to the product's reference serving, not left per 100 g.
    func testFilledValuesFollowTheReferenceServing() async throws {
        let foods = await FoodDatabase.shared.all()
        let per100 = try XCTUnwrap(NutrientFill.filled(oats(), foods: foods).nutrients[.iron])
        let p = oats()
        let half = FoodCandidate(id: "off-2", name: p.name, barcode: "2", source: "off",
                                 servings: [FoodServing(label: "50 g", grams: 50)], nutrients: p.nutrients.scaled(by: 0.5))
        let per50 = try XCTUnwrap(NutrientFill.filled(half, foods: foods).nutrients[.iron])
        XCTAssertEqual(per50, per100 / 2, accuracy: 1e-9)
    }

    func testNothingIsFilledWithoutANameMatchOrWeightOrCloseMakeUp() async {
        let foods = await FoodDatabase.shared.all()
        XCTAssertNil(NutrientFill.filled(oats(name: "Zzqx crunch"), foods: foods).estimate, "no shared name word")
        XCTAssertNil(NutrientFill.filled(oats(grams: nil), foods: foods).estimate, "no weight to compare per 100 g")
        let wrong = FoodCandidate(id: "off-3", name: "Rolled oats", barcode: "3", source: "off",
                                  servings: [FoodServing(label: "100 g", grams: 100)],
                                  nutrients: Nutrients([.energy: 387, .protein: 0, .carbs: 100, .fat: 0, .sugar: 100]))
        XCTAssertNil(NutrientFill.filled(wrong, foods: foods).estimate, "an oat named product with sugar's make-up")
    }

    /// A food already carrying an estimate (from the library) is not filled twice.
    func testAnEstimateIsNotRedone() async {
        let foods = await FoodDatabase.shared.all()
        var p = oats()
        p.estimate = NutrientEstimate(from: "earlier", nutrients: [.iron])
        XCTAssertEqual(NutrientFill.filled(p, foods: foods).estimate?.from, "earlier")
    }

    /// The intake cards say when their numbers include filled estimates, and for how many foods.
    func testCardsCountFoodsWithEstimatesForTheirNutrients() {
        func food(_ id: String, _ estimated: [Nutrient]?) -> FoodLogRow {
            FoodLogRow(id: id, deviceId: "d", name: id, source: "barcode", nutrients: Nutrients([.energy: 100]), createdAt: 1,
                       estimate: estimated.map { NutrientEstimate(from: "Oat flakes (BLS 4.0)", nutrients: $0) })
        }
        let foods = [food("a", [.iron, .magnesium]), food("b", [.vitaminC]), food("c", nil)]
        XCTAssertEqual(noopEstimatedFoodCount(foods, for: [.potassium, .magnesium]), 1)
        XCTAssertEqual(noopEstimatedFoodCount(foods, for: [.iron, .vitaminC]), 2)
        XCTAssertEqual(noopEstimatedFoodCount(foods, for: [.zinc]), 0)
        XCTAssertNil(noopEstimateNote(0))
        XCTAssertEqual(noopEstimateNote(1), "Includes estimates for 1 food whose label leaves these out.")
        XCTAssertEqual(noopEstimateNote(3), "Includes estimates for 3 foods whose labels leave these out.")
    }

    /// EU and EEA phones read EFSA's adult reference values (2017 summary report, Tables 5, 7, 9, 11); others FDA's.
    func testTargetsFollowRegionSexAndAge() {
        XCTAssertEqual(NoopDailyValue.basis(region: "GR"), .efsa)
        XCTAssertEqual(NoopDailyValue.basis(region: "NO"), .efsa, "EEA")
        XCTAssertEqual(NoopDailyValue.basis(region: "US"), .fda)
        XCTAssertEqual(NoopDailyValue.basis(region: "GE"), .fda, "Georgia is outside the EU and EEA")
        XCTAssertEqual(NoopDailyValue.basis(region: nil), .fda)
        let man = NoopDailyValue.efsa(sex: "male", age: 30)
        XCTAssertEqual(man[.vitaminC], 110); XCTAssertEqual(man[.iron], 11); XCTAssertEqual(man[.calcium], 950)
        XCTAssertEqual(man[.zinc], 11.7); XCTAssertEqual(man[.magnesium], 350); XCTAssertEqual(man[.potassium], 3500)
        let woman = NoopDailyValue.efsa(sex: "female", age: 30)
        XCTAssertEqual(woman[.vitaminC], 95); XCTAssertEqual(woman[.iron], 16); XCTAssertEqual(woman[.vitaminA], 650)
        XCTAssertEqual(NoopDailyValue.efsa(sex: "female", age: 55)[.iron], 11, "after menopause")
        XCTAssertEqual(NoopDailyValue.efsa(sex: "male", age: 20)[.calcium], 1000, "18-24")
        XCTAssertEqual(NoopDailyValue.efsa(sex: "nonbinary", age: 30)[.iron], 16, "the higher of the two")
        XCTAssertEqual(Set(man.keys), Set(NoopDailyValue.nutrients), "every tracked nutrient has a target")
        XCTAssertEqual(Set(NoopDailyValue.fda.keys), Set(NoopDailyValue.nutrients))
    }
}
