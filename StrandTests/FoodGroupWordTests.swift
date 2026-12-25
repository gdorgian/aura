import XCTest
@testable import NOOP_Staging

/// A10.1 (accuracy audit, 19 Dec 2026): a food's group comes from whole words, and a dish made from a
/// group's food (a pie, a milk, a spread) earns no credit for it.
final class FoodGroupWordTests: XCTestCase {

    func testAWordInsideAnotherWordIsNotAMatch() {
        XCTAssertNotEqual(FoodQuality.group(of: "Hamburger"), .processedMeat, "hamburger is not ham")
        XCTAssertNil(FoodQuality.group(of: "Nutella"), "Nutella is not nuts")
    }

    func testADishMadeFromAGroupsFoodGetsNoCredit() {
        XCTAssertNil(FoodQuality.group(of: "Apple pie"), "apple pie is not fruit")
        XCTAssertNil(FoodQuality.group(of: "Oat milk"), "oat milk is not a whole grain")
        XCTAssertNil(FoodQuality.group(of: "Blueberry muffin"))
    }

    func testWholeWordsAndPluralsStillMatch() {
        XCTAssertEqual(FoodQuality.group(of: "Hamburger"), .redMeat)
        XCTAssertEqual(FoodQuality.group(of: "Porridge oats"), .wholeGrains)
        XCTAssertEqual(FoodQuality.group(of: "Blueberries"), .fruit)
        XCTAssertEqual(FoodQuality.group(of: "Strawberry"), .fruit)
        XCTAssertEqual(FoodQuality.group(of: "Anchovies"), .fish)
        XCTAssertEqual(FoodQuality.group(of: "Mixed nuts"), .nutsLegumes)
        XCTAssertEqual(FoodQuality.group(of: "Hot dogs"), .processedMeat)
        XCTAssertEqual(FoodQuality.group(of: "Oat porridge with milk"), .wholeGrains, "milk after the dish is not the dish")
    }
}
