import Foundation
import GRDB

// The meal planner's own record: each day's plan (`MealDay`, as JSON) and what the wearer leaves out (`MealDiet`).
// A plan is never food eaten: that is only ever written to the food log.
extension WhoopStore {
    /// Each planned day `from...to`, as JSON.
    public func mealPlans(deviceId: String, from: String, to: String) async throws -> [String: String] {
        try syncRead { db in
            let rows = try Row.fetchAll(db, sql: "SELECT day, plan FROM mealPlanDay WHERE deviceId = ? AND day BETWEEN ? AND ?",
                                        arguments: [deviceId, from, to])
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["day"], $0["plan"]) })
        }
    }

    public func setMealPlan(deviceId: String, day: String, json: String) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT INTO mealPlanDay (deviceId, day, plan) VALUES (?, ?, ?)
                ON CONFLICT(deviceId, day) DO UPDATE SET plan = excluded.plan
                """, arguments: [deviceId, day, json])
        }
    }

    /// What the wearer leaves out; nil until they were asked.
    public func mealDiet(deviceId: String) async throws -> String? {
        try syncRead { db in
            try String.fetchOne(db, sql: "SELECT diet FROM mealPlanDiet WHERE deviceId = ?", arguments: [deviceId])
        }
    }

    public func setMealDiet(deviceId: String, json: String) async throws {
        try syncWrite { db in
            try db.execute(sql: """
                INSERT INTO mealPlanDiet (deviceId, diet) VALUES (?, ?)
                ON CONFLICT(deviceId) DO UPDATE SET diet = excluded.diet
                """, arguments: [deviceId, json])
        }
    }
}
