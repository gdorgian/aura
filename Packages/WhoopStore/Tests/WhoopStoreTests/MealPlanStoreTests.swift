import XCTest
import GRDB
@testable import WhoopStore

/// v71: the meal planner's days and what the wearer leaves out.
final class MealPlanStoreTests: XCTestCase {
    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    private func path(_ name: String) -> String {
        NSTemporaryDirectory() + "whoopstore-mealplan-\(name)-\(UUID().uuidString).sqlite"
    }

    func testOnePlanADayAndOneDiet() async throws {
        let store = try await WhoopStore.inMemory()
        let none = try await store.mealDiet(deviceId: "noop-log")
        XCTAssertNil(none)
        try await store.setMealDiet(deviceId: "noop-log", json: "{}")
        try await store.setMealDiet(deviceId: "noop-log", json: #"{"avoids":["vegan"]}"#)
        let diet = try await store.mealDiet(deviceId: "noop-log")
        XCTAssertEqual(diet, #"{"avoids":["vegan"]}"#)

        for day in ["2026-12-20", "2026-12-23", "2026-12-24"] { try await store.setMealPlan(deviceId: "noop-log", day: day, json: day) }
        try await store.setMealPlan(deviceId: "noop-log", day: "2026-12-24", json: "changed")
        let plans = try await store.mealPlans(deviceId: "noop-log", from: "2026-12-21", to: "2026-12-24")
        XCTAssertEqual(plans, ["2026-12-23": "2026-12-23", "2026-12-24": "changed"])
    }

    /// A store from before v71 gains the empty tables and keeps what it had.
    func testMigratesAStoreFromV69() async throws {
        let p = path("v69"); defer { remove(p) }
        do {
            let queue = try DatabaseQueue(path: p)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v69-finding")
            let has = try await queue.read { db in try db.tableExists("mealPlanDay") || db.tableExists("mealPlanDiet") }
            XCTAssertFalse(has)
            try await queue.write { db in
                try db.execute(sql: "INSERT INTO finding (id, deviceId, at, kind, title, message) VALUES ('a', 'noop-log', 1, 'illness', 't', 'm')")
            }
            try queue.close()
        }
        let store = try await WhoopStore(path: p)
        let plans = try await store.mealPlans(deviceId: "noop-log", from: "2000-01-01", to: "2100-01-01")
        XCTAssertEqual(plans, [:])
        let diet = try await store.mealDiet(deviceId: "noop-log")
        XCTAssertNil(diet)
        let findings = try await store.findings(deviceId: "noop-log")
        XCTAssertEqual(findings.map(\.id), ["a"])
    }

    /// A merged backup adds its days; a day on both sides, and the diet, stay as the store has them.
    func testMergingABackup() async throws {
        let storePath = path("store"), backupPath = path("bak")
        defer { remove(storePath); remove(backupPath) }
        do {
            let bak = try await WhoopStore(path: backupPath)
            try await bak.setMealPlan(deviceId: "noop-log", day: "2026-12-23", json: "backup")
            try await bak.setMealPlan(deviceId: "noop-log", day: "2026-12-24", json: "backup")
            try await bak.setMealDiet(deviceId: "noop-log", json: "backup")
        }
        do {
            let store = try await WhoopStore(path: storePath)
            try await store.setMealPlan(deviceId: "noop-log", day: "2026-12-24", json: "store")
            try await store.setMealDiet(deviceId: "noop-log", json: "store")
        }
        _ = try BackupMerge.merge(into: storePath, from: backupPath)
        let store = try await WhoopStore(path: storePath)
        let plans = try await store.mealPlans(deviceId: "noop-log", from: "2026-12-01", to: "2026-12-31")
        XCTAssertEqual(plans, ["2026-12-23": "backup", "2026-12-24": "store"])
        let diet = try await store.mealDiet(deviceId: "noop-log")
        XCTAssertEqual(diet, "store")
    }

    /// Delete my data deletes by source, so both tables are on that list.
    func testDeletedWithItsSource() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.setMealPlan(deviceId: "noop-log", day: "2026-12-24", json: "a")
        try await store.setMealDiet(deviceId: "noop-log", json: "a")
        try await store.deleteAllData(deviceId: "noop-log")
        let plans = try await store.mealPlans(deviceId: "noop-log", from: "2000-01-01", to: "2100-01-01")
        XCTAssertEqual(plans, [:])
        let diet = try await store.mealDiet(deviceId: "noop-log")
        XCTAssertNil(diet)
    }
}
