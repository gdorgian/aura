#if os(iOS)
import XCTest
import UIKit
@testable import NOOP_Staging

/// A food's picture is found by its name; the specific dish wins over its main ingredient, and every picture named
/// exists in the app.
final class NoopFoodEmojiTests: XCTestCase {

    func testTheDishWinsOverItsIngredient() {
        XCTAssertEqual(NoopFoodEmoji.icon("Chicken breast, grilled"), "food3d-chicken-breast")
        XCTAssertEqual(NoopFoodEmoji.icon("Roast chicken"), "food3d-chicken-whole")
        XCTAssertEqual(NoopFoodEmoji.icon("Chicken"), "food3d-chicken")
        XCTAssertEqual(NoopFoodEmoji.icon("Chicken noodle soup"), "food3d-chicken-soup")
        XCTAssertEqual(NoopFoodEmoji.icon("Peanut butter"), "food3d-peanut-butter")
        XCTAssertEqual(NoopFoodEmoji.icon("Jelly beans"), "food3d-candy")
        XCTAssertEqual(NoopFoodEmoji.icon("Ice cream"), "food3d-sundae")
        XCTAssertEqual(NoopFoodEmoji.icon("Greek salad"), "food3d-greek-salad")
        XCTAssertEqual(NoopFoodEmoji.icon("Boiled egg"), "food3d-boiled-egg")
    }

    func testWholeWordsOnly() {
        XCTAssertEqual(NoopFoodEmoji.icon("Watermelon"), "food3d-watermelon")
        XCTAssertEqual(NoopFoodEmoji.icon("Tomato"), "food3d-tomato")
        XCTAssertEqual(NoopFoodEmoji.icon("Gyros pita"), "food3d-gyros")
        XCTAssertEqual(NoopFoodEmoji.icon("Burrito"), "food3d-wrap")
    }

    func testGeorgianAndGreekDishes() {
        XCTAssertEqual(NoopFoodEmoji.icon("Khinkali"), "food3d-khinkali")
        XCTAssertEqual(NoopFoodEmoji.icon("Adjarian khachapuri"), "food3d-khachapuri")
        XCTAssertEqual(NoopFoodEmoji.icon("Μουσακάς"), "food3d-moussaka")
        XCTAssertEqual(NoopFoodEmoji.icon("Freddo espresso"), "food3d-freddo-espresso")
    }

    func testEveryNamedPictureIsInTheApp() {
        let names = ["Khinkali", "Chicken wings", "Lobster", "Bubble tea", "Hummus", "Baklava", "Paella", "Croissant",
                     "Banana", "Water", "Protein shake", "Omega 3 fish oil", "Nutella", "Tsoureki", "Matcha",
                     "Cheese khinkali", "Freddo cappuccino", "Latte", "Gyros", "Vitamin D3", "Royal jelly", "Chia seeds"]
        for name in names {
            let icon = NoopFoodEmoji.icon(name)
            XCTAssertNotNil(icon, name)
            if let icon { XCTAssertNotNil(UIImage(named: icon), "\(name) → \(icon)") }
        }
    }
}
#endif
