import XCTest
import WhoopStore
@testable import NOOP_Staging

final class FoodLabelReaderTests: XCTestCase {

    /// A European label as the phone reads it: per 100 g first, then per portion.
    func testAEuropeanLabelReadsTheFirstColumnPer100g() {
        let r = FoodLabelReader.read(rows: [
            "Nutrition information", "Typical values per 100g per 45g bar",
            "Energy 1946kJ / 465kcal 876kJ / 209kcal",
            "Fat 21,5 g 9.7 g", "of which saturates 8.9g 4.0g",
            "Carbohydrate 55 g 24.8 g", "of which sugars 31g 14g",
            "Fibre 4.2g 1.9g", "Protein 9.1 g 4.1 g", "Salt 0.38 g 0.17 g",
            "Portion 45 g",
        ])
        XCTAssertEqual(r.reference, FoodServing(label: "100 g", grams: 100))
        XCTAssertEqual(r.nutrients[.energy]!, 465, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.fat]!, 21.5, accuracy: 1e-9, "a comma decimal reads")
        XCTAssertEqual(r.nutrients[.saturatedFat]!, 8.9, accuracy: 1e-9, "saturates is not total fat")
        XCTAssertEqual(r.nutrients[.carbs]!, 55, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.sugar]!, 31, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.fiber]!, 4.2, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.protein]!, 9.1, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.sodium]!, 152, accuracy: 1e-9, "salt becomes sodium")
        XCTAssertEqual(r.serving?.grams, 45)
    }

    /// A US Nutrition Facts panel: one column, per serving, with daily-value percentages to skip.
    func testAUSPanelReadsPerServingAndSkipsPercentages() {
        let r = FoodLabelReader.read(rows: [
            "Nutrition Facts", "8 servings per container", "Serving size 2/3 cup (55g)",
            "Amount per serving", "Calories 230",
            "Total Fat 8g 10%", "Saturated Fat 1g 5%", "Trans Fat 0g",
            "Cholesterol 0mg 0%", "Sodium 160mg 7%", "Total Carbohydrate 37g 13%",
            "Dietary Fiber 4g 14%", "Total Sugars 12g", "Includes 10g Added Sugars 20%",
            "Protein 3g", "Vitamin D 2mcg 10%", "Calcium 260mg 20%", "Iron 8mg 45%", "Potassium 240mg 6%",
        ])
        XCTAssertNil(r.reference)
        XCTAssertEqual(r.serving, FoodServing(label: "2/3 cup (55g)", grams: 55))
        XCTAssertEqual(r.nutrients[.energy]!, 230, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.fat]!, 8, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.saturatedFat]!, 1, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.transFat]!, 0, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.sodium]!, 160, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.carbs]!, 37, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.fiber]!, 4, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.sugar]!, 12, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.addedSugar]!, 10, accuracy: 1e-9, "the amount, not the 20 %")
        XCTAssertEqual(r.nutrients[.protein]!, 3, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.vitaminD]!, 2, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.calcium]!, 260, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.potassium]!, 240, accuracy: 1e-9)
    }

    func testKilojoulesAloneAndLessThanValues() {
        let r = FoodLabelReader.read(rows: ["Per 100 ml", "Energy 180 kJ", "Fat <0.5 g", "Sugars 10.6 g"])
        XCTAssertEqual(r.reference?.label, "100 ml")
        XCTAssertEqual(r.nutrients[.energy]!, 180 / 4.184, accuracy: 1e-9)
        XCTAssertEqual(r.nutrients[.fat]!, 0.25, accuracy: 1e-9, "< 0.5 g reads as half of it")
        XCTAssertEqual(r.nutrients[.sugar]!, 10.6, accuracy: 1e-9)
    }

    func testNothingReadableGivesNothing() {
        let r = FoodLabelReader.read(rows: ["Ingredients: oats, honey", "Best before 12/2027"])
        XCTAssertTrue(r.nutrients.isEmpty)
        XCTAssertNil(r.serving)
    }
}
