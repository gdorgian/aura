import XCTest
@testable import WhoopStore

/// v67: a food kept in My foods with the logged total's grams is repaired only when its log row proves it.
final class MyFoodsServingGramsRepairTests: XCTestCase {
    private let d = "noop-log"

    private func item(_ id: String, at: Int, grams: Double?, kcal: Double = 200, source: String = "label",
                      name: String = "Bar", label: String = "1 bar") -> FoodItemRow {
        FoodItemRow(id: id, deviceId: d, name: name, barcode: "123", source: source,
                    servings: [FoodServing(label: label, grams: grams)], nutrients: Nutrients([.energy: kcal, .protein: 10]),
                    createdAt: at)
    }

    private func logged(_ id: String, at: Int, servings: Double, grams: Double?, kcal: Double = 200,
                        name: String = "Bar", label: String = "1 bar") -> (LogEntryRow, FoodLogRow) {
        (LogEntryRow(id: id, deviceId: d, item: "meal", day: "2026-12-01", start: at, amount: kcal * servings,
                     unit: "kcal", source: "sheet", note: name, createdAt: at),
         FoodLogRow(id: id, deviceId: d, name: name, serving: label, servings: servings, grams: grams, source: "text",
                    barcode: "123", nutrients: Nutrients([.energy: kcal * servings, .protein: 10 * servings]), createdAt: at))
    }

    func testOnlyProvenFoodsGetOneServingsGrams() async throws {
        let store = try await WhoopStore.inMemory()
        let items = [
            item("bug-two", at: 100, grams: 100),          // two 50 g bars logged, total kept
            item("bug-half", at: 200, grams: 25),          // half a bar logged, total kept
            item("one", at: 300, grams: 50),               // one serving logged: already right
            item("edited", at: 400, grams: 50),            // fixed by hand since: grams no longer the total
            item("no-log", at: 500, grams: 100),           // no log row at that time
            item("twice", at: 600, grams: 100),            // two log rows at that time disagree
            item("searched", at: 700, grams: 100, source: "off"),
            item("renamed", at: 800, grams: 100, name: "Granola bar"),
            item("other-kcal", at: 900, grams: 100, kcal: 150),
        ]
        let logs = [
            logged("l1", at: 100, servings: 2, grams: 100),
            logged("l2", at: 200, servings: 0.5, grams: 25),
            logged("l3", at: 300, servings: 1, grams: 50),
            logged("l4", at: 400, servings: 2, grams: 100),
            logged("l6a", at: 600, servings: 2, grams: 100),
            logged("l6b", at: 600, servings: 4, grams: 100),
            logged("l7", at: 700, servings: 2, grams: 100),
            logged("l8", at: 800, servings: 2, grams: 100),
            logged("l9", at: 900, servings: 2, grams: 100),
        ]
        try await store.upsertFoodItems(items)
        try await store.upsertLogEntries(logs.map(\.0))
        try await store.upsertFoodLogs(logs.map(\.1))
        let before = try await store.foodItems(deviceId: d)

        try await store.dbWriter.write { try MyFoodsServingGramsRepair.run($0) }
        let after = Dictionary(uniqueKeysWithValues: try await store.foodItems(deviceId: d).map { ($0.id, $0) })
        XCTAssertEqual(after["bug-two"]?.servings, [FoodServing(label: "1 bar", grams: 50)])
        XCTAssertEqual(after["bug-half"]?.servings, [FoodServing(label: "1 bar", grams: 50)])
        XCTAssertEqual(after["bug-two"]?.nutrients, items[0].nutrients, "nutrients stay as they are")
        for food in before where !["bug-two", "bug-half"].contains(food.id) {
            XCTAssertEqual(after[food.id], food, "\(food.id) must stay exactly as it was")
        }

        // Running it again changes nothing.
        let once = try await store.foodItems(deviceId: d)
        try await store.dbWriter.write { try MyFoodsServingGramsRepair.run($0) }
        let again = try await store.foodItems(deviceId: d)
        XCTAssertEqual(again, once)
    }
}
