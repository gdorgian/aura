import XCTest
@testable import StrandAnalytics

final class LastNightPrefillTests: XCTestCase {
    private let sleep = 1_700_000_000
    private func food(hoursBefore h: Double, kcal: Double = 300, alcohol: Double = 0) -> LastNightPrefill.Food {
        .init(start: sleep - Int(h * 3600), kcal: kcal, alcoholG: alcohol)
    }

    func testTwoGlassesOfWineAreTwoDrinks() {
        let foods = [food(hoursBefore: 4, alcohol: 14), food(hoursBefore: 3.5, alcohol: 14)]
        XCTAssertEqual(LastNightPrefill.drinks(foods, sleep: sleep), 2)
    }

    func testASmallSipIsStillOneDrink() {
        XCTAssertEqual(LastNightPrefill.drinks([food(hoursBefore: 2, alcohol: 3)], sleep: sleep), 1)
    }

    func testNoAlcoholOffersNothing() {
        XCTAssertNil(LastNightPrefill.drinks([food(hoursBefore: 2)], sleep: sleep))
    }

    func testAlcoholFromTheMorningBeforeDoesNotCount() {
        XCTAssertNil(LastNightPrefill.drinks([food(hoursBefore: 13, alcohol: 28)], sleep: sleep))
    }

    func testFoodAfterFallingAsleepDoesNotCount() {
        XCTAssertNil(LastNightPrefill.drinks([food(hoursBefore: -1, alcohol: 28)], sleep: sleep))
        XCTAssertFalse(LastNightPrefill.lateMeal([food(hoursBefore: -1)], sleep: sleep))
    }

    func testDinnerTwoHoursBeforeSleepIsLate() {
        XCTAssertTrue(LastNightPrefill.lateMeal([food(hoursBefore: 2)], sleep: sleep))
    }

    func testDinnerFourHoursBeforeSleepIsNotLate() {
        XCTAssertFalse(LastNightPrefill.lateMeal([food(hoursBefore: 4)], sleep: sleep))
    }

    func testAZeroCalorieDrinkIsNotALateMeal() {
        XCTAssertFalse(LastNightPrefill.lateMeal([food(hoursBefore: 1, kcal: 0)], sleep: sleep))
    }
}
