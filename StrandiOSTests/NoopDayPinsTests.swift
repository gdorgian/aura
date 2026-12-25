import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The Timeline's rings (12 Nov 2026): what is pinned, and what each ring reads.
final class NoopDayPinsTests: XCTestCase {
    private let targets = NutritionTargets(maintenance: .init(kcal: 2000, measured: false, days: 0), calories: 2000, protein: 120, carbs: 250, fat: 70, fiber: 30,
                                           sodium: 2300, addedSugar: 50, water: 2500)

    func testNothingStoredMeansTheDefaultsAndUnknownIdsAreDropped() {
        XCTAssertEqual(NoopDayPins.load(""), NoopDayPins.defaults)
        XCTAssertEqual(NoopDayPins.load("protein,bogus,vitaminD"), ["protein", "vitaminD"])
        XCTAssertEqual(NoopDayPins.load(NoopDayPins.save(["water", "iron"])), ["water", "iron"])
        XCTAssertEqual(NoopDayPins.load(NoopDayPins.save([])), [])
    }

    func testGoalsReadLeftOrOverAndDailyValuesReadAPercent() {
        let v = NoopDayPinValues(eaten: Nutrients([.energy: 2233, .protein: 72, .sodium: 2500, .vitaminD: 5]), targets: targets)
        XCTAssertEqual(v.ring("energy").value, "233")
        XCTAssertEqual(v.ring("energy").word, "over")
        XCTAssertEqual(v.ring("protein").value, "48g")
        XCTAssertEqual(v.ring("protein").word, "left")
        XCTAssertEqual(v.ring("sodium").word, "over")
        XCTAssertEqual(v.ring("vitaminD").value, "25%")
        XCTAssertEqual(v.ring("vitaminD").fraction, 0.25, accuracy: 0.001)
    }

    /// Water tracking off: the water ring is neither drawn nor offered, and an edit keeps it pinned for later.
    func testWaterOffWithholdsTheWaterRing() {
        let stored = NoopDayPins.save(["recovery", "water", "protein"])
        XCTAssertEqual(NoopDayPins.load(stored, foodOn: true, waterOn: false), ["recovery", "protein"])
        XCTAssertEqual(NoopDayPins.kept(stored, foodOn: true, waterOn: false), ["water"])
        XCTAssertEqual(NoopDayPins.load(stored, foodOn: true, waterOn: true), ["recovery", "water", "protein"])
        XCTAssertEqual(NoopDayPins.load("", foodOn: false, waterOn: false), ["recovery", "sleep", "strain"])
        XCTAssertEqual(NoopDayPins.kept(stored, foodOn: false, waterOn: false), ["water", "protein"])
    }

    /// The fourth tab falls back while its page is off, and comes back when it is on again.
    func testFourthTabFallsBackWhileItsPageIsOff() {
        XCTAssertEqual(NoopFourthTab.resolved("water", foodOn: true, waterOn: false), .nutrition)
        XCTAssertEqual(NoopFourthTab.resolved("water", foodOn: false, waterOn: false), .sleep)
        XCTAssertEqual(NoopFourthTab.resolved("water", foodOn: true, waterOn: true), .water)
        XCTAssertEqual(NoopFourthTab.resolved("nutrition", foodOn: false, waterOn: true), .water)
        XCTAssertEqual(NoopFourthTab.resolved("nutrition", foodOn: false, waterOn: false), .sleep)
        XCTAssertEqual(NoopFourthTab.resolved("sleep", foodOn: false, waterOn: false), .sleep)
        XCTAssertEqual(NoopFourthTab.choices(foodOn: true, waterOn: false), [.nutrition, .sleep, .sober])
        XCTAssertEqual(NoopFourthTab.choices(foodOn: false, waterOn: false), [.sleep, .sober])
    }

    /// Today's and Nutrition's water cards leave the page while water tracking is off; others stay.
    @MainActor
    func testWaterCardsAreWithdrawnWhileWaterIsOff() {
        XCTAssertTrue(NoopPageLayout.withdrawn("water-glass", foodOn: true, waterOn: false))
        XCTAssertTrue(NoopPageLayout.withdrawn("intake-water", foodOn: true, waterOn: false))
        XCTAssertFalse(NoopPageLayout.withdrawn("water-glass", foodOn: true, waterOn: true))
        XCTAssertFalse(NoopPageLayout.withdrawn("sleep-tide", foodOn: true, waterOn: false))
        XCTAssertTrue(NoopPageLayout.withdrawn("tile-food", foodOn: false, waterOn: true))
        XCTAssertTrue(NoopPageLayout.withdrawn("tile-cycle", foodOn: true, waterOn: true, cycleOn: false))
        XCTAssertFalse(NoopPageLayout.withdrawn("tile-cycle", foodOn: true, waterOn: true, cycleOn: true))
        XCTAssertTrue(NoopPageLayout.withdrawn("progress", medalsOn: false))
        XCTAssertFalse(NoopPageLayout.withdrawn("progress", medalsOn: true))
    }

    func testNoReadingIsADashNotAZero() {
        let v = NoopDayPinValues()
        XCTAssertEqual(v.ring("recovery").value, "—")
        XCTAssertEqual(v.ring("sleep").value, "—")
        XCTAssertEqual(v.ring("score").word, "locked")
    }
}
