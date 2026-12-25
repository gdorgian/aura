import GRDB
import XCTest
@testable import WhoopStore

final class FoodStoreTests: XCTestCase {
    func testNutrientsScaleSumAndKeepUnknownApartFromZero() {
        let egg = Nutrients([.energy: 78, .protein: 6.3, .fat: 5.3, .carbs: 0.6])
        let two = egg.scaled(by: 2)
        XCTAssertEqual(two[.protein]!, 12.6, accuracy: 1e-9)
        XCTAssertNil(two[.fiber], "unknown stays unknown")
        let toast = Nutrients([.energy: 80, .carbs: 14, .fiber: 2])
        let day = Nutrients.total([two, toast])
        XCTAssertEqual(day.kcal, 236, accuracy: 1e-9)
        XCTAssertEqual(day[.fiber]!, 2, accuracy: 1e-9, "a nutrient known for one food sums what is known")
        XCTAssertEqual(Nutrients([.protein: 10, .carbs: 10, .fat: 10]).energyFromMacros, 170, accuracy: 1e-9)
        XCTAssertNil(Nutrients([.sodium: -1, .iron: .nan]).values.first, "negative and NaN are dropped")
    }

    func testNutrientsJSONRoundTripIgnoresUnknownKeys() {
        let n = Nutrients([.energy: 120, .vitaminB12: 1.1])
        XCTAssertEqual(Nutrients(json: n.json), n)
        let future = Nutrients(json: #"{"energy":5,"omega9":3}"#)
        XCTAssertEqual(future, Nutrients([.energy: 5]))
        XCTAssertTrue(Nutrients(json: "not json").isEmpty)
    }

    /// v54: which nutrients were filled, and from what, survives a save in the library and in the log; a row saved
    /// without one reads back as nothing estimated.
    func testNutrientEstimateRoundTrips() async throws {
        let store = try await WhoopStore.inMemory()
        let estimate = NutrientEstimate(from: "Oat flakes (BLS 4.0)", nutrients: [.iron, .magnesium])
        try await store.upsertFoodItems([
            FoodItemRow(id: "oats", deviceId: "d", name: "Oat bar", barcode: "123", source: "off",
                        servings: [FoodServing(label: "100 g", grams: 100)],
                        nutrients: Nutrients([.energy: 400, .iron: 4.4]), createdAt: 1, estimate: estimate),
            FoodItemRow(id: "plain", deviceId: "d", name: "Apple", source: "custom",
                        servings: [FoodServing(label: "1 apple", grams: 180)], nutrients: Nutrients([.energy: 95]),
                        createdAt: 2)])
        let items = try await store.foodItems(deviceId: "d")
        XCTAssertEqual(items.first { $0.id == "oats" }?.estimate, estimate)
        XCTAssertNil(items.first { $0.id == "plain" }?.estimate)
        try await store.upsertFoodLogs([
            FoodLogRow(id: "snack", deviceId: "d", name: "Oat bar", source: "barcode", foodId: "oats",
                       nutrients: Nutrients([.energy: 200, .iron: 2.2]), createdAt: 3, estimate: estimate)])
        let logged = try await store.foodLogs(deviceId: "d", ids: ["snack"])
        XCTAssertEqual(logged.first?.estimate, estimate)
    }

    /// v55: a recipe keeps its ingredients through a save; a food saved without them reads back as nil.
    /// v68: a food's NOVA group and ingredients survive in the library and in the log, and a later save replaces them.
    func testMakeupRoundTrips() async throws {
        let store = try await WhoopStore.inMemory()
        let made = FoodMakeup(nova: 4, parts: [.init(name: "Tomato", share: 0.25), .init(name: "Sausage", share: 0.75, nova: 4, packaged: true)])
        XCTAssertNil(FoodMakeup(nova: 5))
        XCTAssertNil(FoodMakeup())
        try await store.upsertFoodItems([
            FoodItemRow(id: "a", deviceId: "d", name: "Pizza", source: "off", servings: [], nutrients: Nutrients([.energy: 400]), createdAt: 1, makeup: made)])
        let item = try await store.foodItems(deviceId: "d").first
        XCTAssertEqual(item?.makeup, made)
        try await store.upsertLogEntries([LogEntryRow(id: "l", deviceId: "d", item: "meal", day: "2026-12-20", start: 1, amount: 400, unit: "kcal", source: "sheet", createdAt: 1)])
        var row = FoodLogRow(id: "l", deviceId: "d", name: "Pizza", source: "off", nutrients: Nutrients([.energy: 400]), createdAt: 1, makeup: made)
        try await store.upsertFoodLogs([row])
        var logged = try await store.foodLogs(deviceId: "d", from: "2026-12-20", to: "2026-12-20")
        XCTAssertEqual(logged.first?.food.makeup, made)
        row.makeup = nil
        try await store.upsertFoodLogs([row])
        logged = try await store.foodLogs(deviceId: "d", from: "2026-12-20", to: "2026-12-20")
        XCTAssertNil(logged.first?.food.makeup)
    }

    /// The columns are added to a database that has food in it: every row stays, and reads as "not known".
    func testMakeupMigrationKeepsLoggedFood() throws {
        let db = try DatabaseQueue()
        let migrator = WhoopStore.makeMigrator()
        try migrator.migrate(db, upTo: "v67-my-foods-serving-grams")
        try db.write { db in
            try db.execute(sql: "INSERT INTO foodLog (id, deviceId, name, servings, source, nutrients, createdAt) VALUES ('l', 'd', 'Soup', 1, 'text', '{\"energy\":90}', 1)")
        }
        try migrator.migrate(db)
        try db.read { db in
            let row = try XCTUnwrap(Row.fetchOne(db, sql: "SELECT * FROM foodLog"))
            XCTAssertEqual(row["name"], "Soup")
            XCTAssertNil(row["makeup"] as String?)
            XCTAssertTrue(try db.columns(in: "foodItem").contains { $0.name == "makeup" })
        }
    }

    func testARecipeIsMadeOfItsIngredients() {
        func part(_ name: String, _ kcal: Double, brand: String? = nil, makeup: FoodMakeup? = nil) -> RecipeIngredient {
            RecipeIngredient(name: name, brand: brand, amount: "1", nutrients: Nutrients([.energy: kcal]), source: "off", makeup: makeup)
        }
        let inner = FoodMakeup(parts: [.init(name: "Basil", share: 0.5), .init(name: "Oil", share: 0.5)])
        let made = FoodMakeup.of([part("Pasta", 300, brand: "X", makeup: FoodMakeup(nova: 1)), part("Pesto", 100, makeup: inner)])
        XCTAssertEqual(made?.parts, [.init(name: "Pasta", share: 0.75, nova: 1, packaged: true),
                                     .init(name: "Basil", share: 0.125), .init(name: "Oil", share: 0.125)])
        XCTAssertNil(FoodMakeup.of([]))
    }

    func testRecipeIngredientsRoundTrip() async throws {
        let store = try await WhoopStore.inMemory()
        let banana = RecipeIngredient(name: "Banana", amount: "2 bananas", grams: 236,
                                      nutrients: Nutrients([.energy: 210, .carbs: 54]), source: "usda")
        let milk = RecipeIngredient(name: "Almond milk", brand: "Alpro", amount: "250 ml", grams: 250,
                                    nutrients: Nutrients([.energy: 33, .fat: 2.8]), source: "off", barcode: "5411188112709")
        try await store.upsertFoodItems([
            FoodItemRow(id: "r1", deviceId: "d", name: "Protein shake", source: "recipe",
                        servings: [FoodServing(label: "1 shake")], nutrients: Nutrients.total([banana.nutrients, milk.nutrients]),
                        createdAt: 1, ingredients: [banana, milk]),
            FoodItemRow(id: "f1", deviceId: "d", name: "Apple", source: "custom", servings: [], nutrients: Nutrients([.energy: 52]),
                        createdAt: 2),
        ])
        let items = try await store.foodItems(deviceId: "d")
        XCTAssertEqual(items.first { $0.id == "r1" }?.ingredients, [banana, milk])
        XCTAssertNil(items.first { $0.id == "f1" }?.ingredients)
    }

    func testFoodLogJoinsItsDayAndDeletes() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLogEntries([
            LogEntryRow(id: "lunch", deviceId: "d", item: "meal", day: "2026-11-08", start: 2_000, amount: 529,
                        unit: "kcal", source: "sheet", note: "Chicken gyro", createdAt: 2_000),
            LogEntryRow(id: "breakfast", deviceId: "d", item: "meal", day: "2026-11-08", start: 1_000, amount: 300,
                        unit: "kcal", source: "sheet", createdAt: 1_000),
            LogEntryRow(id: "yesterday", deviceId: "d", item: "meal", day: "2026-11-07", start: 500, source: "sheet",
                        createdAt: 500),
        ])
        try await store.upsertFoodLogs([
            FoodLogRow(id: "lunch", deviceId: "d", name: "Chicken gyro", serving: "1 sandwich", source: "manual",
                       nutrients: Nutrients([.energy: 529, .protein: 19.3]), createdAt: 2_000),
            FoodLogRow(id: "breakfast", deviceId: "d", name: "Oats", servings: 1.5, grams: 60, source: "search",
                       nutrients: Nutrients([.energy: 300]), createdAt: 1_000),
            FoodLogRow(id: "yesterday", deviceId: "d", name: "Apple", source: "manual",
                       nutrients: Nutrients([.energy: 95]), createdAt: 500),
        ])
        let today = try await store.foodLogs(deviceId: "d", from: "2026-11-08", to: "2026-11-08")
        XCTAssertEqual(today.map(\.food.name), ["Oats", "Chicken gyro"], "in eating order")
        XCTAssertEqual(today.first?.food.servings, 1.5)
        XCTAssertEqual(today.last?.food.nutrients[.protein], 19.3)

        var edited = today[1].food
        edited.servings = 2
        edited.nutrients = edited.nutrients.scaled(by: 2)
        try await store.upsertFoodLogs([edited])
        let again = try await store.foodLogs(deviceId: "d", ids: ["lunch"])
        XCTAssertEqual(again.first?.nutrients.kcal, 1058)
        XCTAssertEqual(again.first?.createdAt, 2_000)

        let removed = try await store.deleteFoodLogs(ids: ["lunch", "nope"])
        XCTAssertEqual(removed, 1)
        let left = try await store.foodLogs(deviceId: "d", from: "2026-11-07", to: "2026-11-08")
        XCTAssertEqual(left.map(\.day), ["2026-11-07", "2026-11-08"])
    }

    func testLibraryOrdersFavouritesThenRecentAndFindsBarcodes() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertFoodItems([
            FoodItemRow(id: "a", deviceId: "d", name: "Yoghurt", barcode: "5200", source: "off",
                        servings: [FoodServing(label: "1 pot", grams: 150)], nutrients: Nutrients([.energy: 144]),
                        lastUsed: 100, createdAt: 1),
            FoodItemRow(id: "b", deviceId: "d", name: "Magnesium", source: "custom", servings: [],
                        nutrients: Nutrients(), favorite: true, createdAt: 2),
            FoodItemRow(id: "c", deviceId: "d", name: "Banana", source: "usda", servings: [], nutrients: Nutrients(),
                        lastUsed: 200, createdAt: 3),
        ])
        let items = try await store.foodItems(deviceId: "d")
        XCTAssertEqual(items.map(\.id), ["b", "c", "a"])
        XCTAssertEqual(items.last?.servings, [FoodServing(label: "1 pot", grams: 150)])
        XCTAssertEqual(items.first?.servings.first?.label, "1 serving", "a food always has a serving")
        let hasFood = try await store.hasFoodItems(deviceId: "d")
        let otherHasFood = try await store.hasFoodItems(deviceId: "other")
        XCTAssertTrue(hasFood)
        XCTAssertFalse(otherHasFood)
        let found = try await store.foodItem(deviceId: "d", barcode: "5200")
        XCTAssertEqual(found?.name, "Yoghurt")
        let gone = try await store.deleteFoodItems(ids: ["a"])
        XCTAssertEqual(gone, 1)
    }

    func testOldPackagedFoodLearnsHowItWasMadeAndNothingElseChanges() async throws {
        let store = try await WhoopStore.inMemory()
        func log(_ id: String, _ code: String?, at: Int, _ makeup: FoodMakeup? = nil) -> FoodLogRow {
            FoodLogRow(id: id, deviceId: "d", name: id, source: "barcode", barcode: code, nutrients: Nutrients([.energy: 100]),
                       createdAt: at, makeup: makeup)
        }
        try await store.upsertFoodLogs([
            log("old crisps", "50000001", at: 1), log("crisps again", "50000001", at: 5), log("biscuit", "50000002", at: 9),
            log("cola", "50000003", at: 2), log("cola now", "50000003", at: 8, FoodMakeup(nova: 4)), log("apple", nil, at: 7),
        ])
        let open = try await store.barcodesWithoutMakeup(deviceId: "d")
        XCTAssertEqual(open, ["50000002", "50000001"], "newest first; the cola is known from its other row")
        let filled = try await store.fillMakeup(deviceId: "d", barcode: "50000001", XCTUnwrap(FoodMakeup(nova: 4)))
        XCTAssertEqual(filled, 2)
        let other = try await store.fillMakeup(deviceId: "d", barcode: "50000003", XCTUnwrap(FoodMakeup(nova: 1)))
        XCTAssertEqual(other, 0, "what is known stays")
        let rows = try await store.foodLogs(deviceId: "d", ids: ["old crisps", "crisps again", "biscuit", "cola", "apple"])
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        XCTAssertEqual(byId["old crisps"], log("old crisps", "50000001", at: 1, FoodMakeup(nova: 4)))
        XCTAssertEqual(byId["crisps again"]?.makeup?.nova, 4)
        XCTAssertEqual(byId["cola"]?.makeup?.nova, 4)
        XCTAssertNil(byId["biscuit"]?.makeup)
        XCTAssertNil(byId["apple"]?.makeup)
    }

    func testOnlyRealBarcodesAreAskedAFewAtATime() {
        let codes = ["12345678", "abc", "123", "87654321", "5449000000996"]
        XCTAssertEqual(MakeupBackfill.due(codes, asked: [:], today: 100, limit: 2), ["12345678", "87654321"])
        XCTAssertEqual(MakeupBackfill.due(codes, asked: ["12345678": 99, "87654321": 10], today: 100, limit: 3),
                       ["87654321", "5449000000996"], "one asked yesterday waits, one asked 90 days ago is due")
    }

    func testDeviceWipeClearsFood() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertFoodLogs([FoodLogRow(id: "x", deviceId: "d", name: "x", source: "manual",
                                                   nutrients: Nutrients(), createdAt: 1)])
        try await store.upsertFoodItems([FoodItemRow(id: "y", deviceId: "d", name: "y", source: "custom",
                                                     servings: [], nutrients: Nutrients(), createdAt: 1)])
        try await store.deleteAllData(deviceId: "d")
        let logs = try await store.foodLogs(deviceId: "d", ids: ["x"])
        let items = try await store.foodItems(deviceId: "d")
        XCTAssertTrue(logs.isEmpty)
        XCTAssertTrue(items.isEmpty)
    }
}
