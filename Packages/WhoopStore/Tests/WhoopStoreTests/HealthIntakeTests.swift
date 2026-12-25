import XCTest
@testable import WhoopStore

final class HealthIntakeTests: XCTestCase {
    private func row(_ id: String = "m-food-1", item: String = "food", start: Int? = 1_000, amount: Double? = 400,
                     unit: String? = "kcal", source: String = "sheet") -> LogEntryRow {
        LogEntryRow(id: id, deviceId: "log", item: item, day: "2026-12-22", start: start, amount: amount, unit: unit,
                    source: source, createdAt: 900)
    }

    private func food(_ nutrients: [Nutrient: Double], estimated: [Nutrient] = []) -> FoodLogRow {
        FoodLogRow(id: "m-food-1", deviceId: "log", name: "Oat bowl", source: "manual", nutrients: Nutrients(nutrients), createdAt: 900,
                   estimate: estimated.isEmpty ? nil : NutrientEstimate(from: "Oats", nutrients: estimated))
    }

    // MARK: The switch

    func testTheSwitchStartsOnOnlyWhereFoodOrWaterWasWritten() {
        func on(_ stored: Bool?, food: Bool, water: Bool) -> Bool {
            HealthIntakeKind.startsOn(stored: stored, foodAllowed: food, waterAllowed: water)
        }
        XCTAssertTrue(on(nil, food: true, water: true))
        XCTAssertTrue(on(nil, food: true, water: false))
        XCTAssertTrue(on(nil, food: false, water: true))
        XCTAssertFalse(on(nil, food: false, water: false), "never connected, or neither allowed")
        XCTAssertFalse(on(false, food: true, water: true), "turned off, here or in the backup")
        XCTAssertTrue(on(true, food: false, water: false), "turned on in the backup")
    }

    // MARK: Asking iOS again

    func testAnUpdateAsksOnlyForAKindItAdded() {
        let core = ["read:Water", "write:Sleep"]
        // Stored by the version that listed food with everything else.
        let before = "read:Water,write:Energy,write:Protein,write:Sleep"
        XCTAssertFalse(HealthAskedTypes.needsAsking(core, asked: before), "food left the set: nothing to ask")
        XCTAssertFalse(HealthAskedTypes.needsAsking(core.reversed(), asked: "write:Sleep,read:Water"), "order is nothing new")
        XCTAssertTrue(HealthAskedTypes.needsAsking(core + ["read:Height"], asked: before))
        XCTAssertTrue(HealthAskedTypes.needsAsking(core + ["write:Water"], asked: before), "reading it is not writing it")
        XCTAssertTrue(HealthAskedTypes.needsAsking(core, asked: nil))
        XCTAssertTrue(HealthAskedTypes.needsAsking(core, asked: "Water,Sleep"), "the first versions kept no role")
    }

    func testAKindAskedOnceStaysAsked() {
        let before = "read:Water,write:Energy"
        let now = HealthAskedTypes.adding(["read:Water", "write:Sleep"], to: before)
        XCTAssertEqual(now, "read:Water,write:Energy,write:Sleep")
        XCTAssertFalse(HealthAskedTypes.needsAsking(["write:Energy"], asked: now))
        XCTAssertEqual(HealthAskedTypes.adding(["read:Water"], to: nil), "read:Water")
    }

    // MARK: What is written

    func testAFoodCarriesOnlyWhatIsKnown() throws {
        let entry = try XCTUnwrap(HealthIntakeEntry.food(row(), food([.energy: 400, .protein: 12, .iron: 3, .sugar: 0], estimated: [.iron]), water: nil))
        XCTAssertEqual(entry.amounts, [.energy: 400, .protein: 12], "no estimate, no zero, nothing made up")
        XCTAssertEqual(entry.healthKey, "noop:food:m-food-1", "the key earlier versions wrote, so an edit finds their copy")
        XCTAssertEqual(entry.at, 1_000)
        XCTAssertEqual(entry.name, "Oat bowl")
    }

    func testEachSampleHasItsOwnStableSyncId() throws {
        let entry = try XCTUnwrap(HealthIntakeEntry.food(row(), food([.energy: 400, .protein: 12]), water: nil))
        XCTAssertEqual(entry.syncId(.energy), "noop:food:m-food-1:energy")
        XCTAssertNotEqual(entry.syncId(.energy), entry.syncId(.protein))
    }

    func testADrinkLoggedAsFoodBringsItsCaffeineAndCountedWater() {
        let latte = food([.energy: 120, .caffeine: 80, .water: 210])
        XCTAssertEqual(HealthIntakeEntry.food(row(), latte, water: 200)?.amounts, [.energy: 120, .caffeine: 80, .water: 200])
        XCTAssertEqual(HealthIntakeEntry.food(row(), latte, water: nil)?.amounts, [.energy: 120, .caffeine: 80])
        XCTAssertEqual(HealthIntakeEntry.food(row(), food([.energy: 5]), water: 240)?.amounts, [.energy: 5],
                       "water worked out for a drink with no water value is not written")
    }

    func testNothingReadFromHealthIsWrittenBack() {
        XCTAssertNil(HealthIntakeEntry.food(row("h-food-1", source: "health"), food([.energy: 400]), water: nil))
        XCTAssertNil(HealthIntakeEntry.caffeine(row("caffeine-1", item: "coffee", amount: 95, unit: "mg", source: "health")))
    }

    func testNoTimeOrNoAmountIsNotWritten() {
        XCTAssertNil(HealthIntakeEntry.food(row(start: nil), food([.energy: 400]), water: nil))
        XCTAssertNil(HealthIntakeEntry.food(row(), food([.iron: 3], estimated: [.iron]), water: nil))
        XCTAssertNil(HealthIntakeEntry.caffeine(row(item: "coffee", amount: nil, unit: nil)), "an unknown dose is not zero")
        XCTAssertNil(HealthIntakeEntry.caffeine(row(item: "tea", amount: 2, unit: nil)), "two cups are not 2 mg")
        XCTAssertNil(HealthIntakeEntry.water(id: "w", ml: 0, at: 1), "wine counts no water")
        XCTAssertEqual(HealthIntakeEntry.caffeine(row(item: "coffee", amount: 95, unit: "mg"))?.amounts, [.caffeine: 95])
        XCTAssertEqual(HealthIntakeEntry.water(id: "w", ml: 225, at: 1)?.healthKey, "noop:water:w")
    }

    func testADishKeepsWhatIsEstimatedInItsParts() {
        XCTAssertEqual(NutrientEstimate.together([nil, NutrientEstimate(from: "Oats", nutrients: [.iron]),
                                                  NutrientEstimate(from: "Milk", nutrients: [.calcium, .iron])]),
                       NutrientEstimate(from: "Milk, Oats", nutrients: [.calcium, .iron]))
        XCTAssertNil(NutrientEstimate.together([nil, nil]))
    }

    func testARecipeSavedBeforeEstimatesStillReads() throws {
        let old = #"[{"id":"a","name":"Oats","amount":"40 g","nutrients":{},"source":"usda"}]"#
        XCTAssertEqual(RecipeIngredient.decodeList(old)?.first?.name, "Oats")
        let new = RecipeIngredient(id: "a", name: "Oats", amount: "40 g", nutrients: Nutrients([.iron: 2]), source: "off",
                                   estimate: NutrientEstimate(from: "Oats", nutrients: [.iron]))
        XCTAssertEqual(RecipeIngredient.decodeList(RecipeIngredient.encodeList([new])), [new])
    }

    // MARK: When

    func testARecordWaitsOnceHoweverOftenItChanges() {
        var queue = HealthIntakeQueue()
        queue.mark(.food, id: "a")
        queue.mark(.food, id: "a")
        queue.mark(.caffeine, id: "a")
        XCTAssertEqual(queue.marks.count, 2)
    }

    func testAFinishedPassLeavesNothingToWriteAgain() {
        var queue = HealthIntakeQueue()
        queue.mark(.food, id: "a")
        queue.settle(Array(queue.marks.values))
        XCTAssertTrue(queue.isEmpty)
    }

    func testAChangeDuringAPassIsKeptForTheNext() {
        var queue = HealthIntakeQueue()
        queue.mark(.water, id: "a", day: "2026-12-22")
        queue.mark(.water, id: "b", day: "2026-12-22")
        let read = Array(queue.marks.values)
        queue.mark(.water, id: "a", day: "2026-12-22")   // edited or removed while Health was being written
        queue.settle(read)
        XCTAssertEqual(queue.marks.values.map(\.id), ["a"])
    }

    func testVersionsAlwaysClimb() {
        var queue = HealthIntakeQueue()
        XCTAssertEqual(queue.nextVersion(now: 100), 100)
        XCTAssertEqual(queue.nextVersion(now: 100), 101, "two passes in one second")
        XCTAssertEqual(queue.nextVersion(now: 50), 102, "the clock went back")
    }

    func testTheQueueSurvivesARelaunch() throws {
        var queue = HealthIntakeQueue()
        queue.mark(.water, id: "a", day: "2026-12-22")
        _ = queue.nextVersion(now: 100)
        XCTAssertEqual(try JSONDecoder().decode(HealthIntakeQueue.self, from: JSONEncoder().encode(queue)), queue)
    }
}
