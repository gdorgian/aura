import Foundation
import GRDB

extension WhoopStore {
    /// How far `repairEmptiedHealthDays` has come, as yyyyMMdd. In the store itself, so a restored backup from before
    /// the fix is repaired too.
    private static func healthDayRepairCursor(deviceId: String) -> String { "healthDayRepair:" + deviceId }
    private static let healthDayRepairDone = 99_999_999

    /// Fills `limit` of the days an old weigh-in emptied (fixed 24 Dec 2026) from the same day's points in
    /// `metricSeries`, oldest first. Returns false once every day before `before` has been looked at.
    ///
    /// Only a row that holds nothing but the weight is touched. A single missing value can be one the wearer deleted
    /// in Health, whose point stays in the series, so it is left alone. Recovery and a file's steps in `dailyMetric`
    /// have no point here and are not made up.
    public func repairEmptiedHealthDays(deviceId: String, before: String, limit: Int = 60) async throws -> Bool {
        let name = Self.healthDayRepairCursor(deviceId: deviceId)
        return try syncWrite { db in
            let done = try Int.fetchOne(db, sql: "SELECT value FROM cursors WHERE name = ?", arguments: [name]) ?? 0
            guard done < Self.healthDayRepairDone else { return false }
            let after = String(format: "%04d-%02d-%02d", done / 10_000, done / 100 % 100, done % 100)
            let days = try String.fetchAll(db, sql: """
                SELECT day FROM appleDaily
                WHERE deviceId = ?1 AND day > ?2 AND day < ?3 AND steps IS NULL AND activeKcal IS NULL
                  AND basalKcal IS NULL AND vo2max IS NULL AND avgHr IS NULL AND maxHr IS NULL AND walkingHr IS NULL
                UNION
                SELECT day FROM dailyMetric
                WHERE deviceId = ?1 AND day > ?2 AND day < ?3 AND totalSleepMin IS NULL AND deepMin IS NULL
                  AND remMin IS NULL AND lightMin IS NULL AND restingHr IS NULL AND avgHrv IS NULL AND spo2Pct IS NULL
                  AND respRateBpm IS NULL
                ORDER BY day LIMIT ?4
                """, arguments: [deviceId, after, before, limit])
            for day in days { try Self.repairHealthDay(day, deviceId: deviceId, in: db) }

            // A full piece can have more after it. A day that is no date ends the work rather than repeating it.
            let reached = days.count == limit ? days.last.flatMap { Int($0.replacingOccurrences(of: "-", with: "")) } : nil
            try db.execute(sql: """
                INSERT INTO cursors (name, value) VALUES (?, ?)
                ON CONFLICT(name) DO UPDATE SET value = excluded.value
                """, arguments: [name, reached ?? Self.healthDayRepairDone])
            return reached != nil
        }
    }

    private static func repairHealthDay(_ day: String, deviceId: String, in db: Database) throws {
        let points = try Row.fetchAll(db, sql: "SELECT key, value FROM metricSeries WHERE deviceId = ? AND day = ?",
                                      arguments: [deviceId, day])
        let value = Dictionary(points.map { ($0["key"] as String, $0["value"] as Double) }, uniquingKeysWith: { a, _ in a })
        func whole(_ key: String) -> Int? {
            value[key].flatMap { $0.isFinite && abs($0) < 1e9 ? Int($0.rounded()) : nil }
        }
        // The conditions are repeated here, because one of the day's two rows can be whole.
        try db.execute(sql: """
            UPDATE appleDaily SET steps = ?, activeKcal = ?, basalKcal = ?, vo2max = ?, avgHr = ?, maxHr = ?, walkingHr = ?
            WHERE deviceId = ? AND day = ? AND steps IS NULL AND activeKcal IS NULL AND basalKcal IS NULL
              AND vo2max IS NULL AND avgHr IS NULL AND maxHr IS NULL AND walkingHr IS NULL
            """, arguments: [whole("steps"), value["active_kcal"], value["basal_kcal"], value["vo2max"], whole("avg_hr"),
                             whole("max_hr"), whole("walking_hr"), deviceId, day])
        try db.execute(sql: """
            UPDATE dailyMetric SET totalSleepMin = ?, deepMin = ?, remMin = ?, lightMin = ?, restingHr = ?, avgHrv = ?,
                                   avgSdnn = COALESCE(avgSdnn, ?), spo2Pct = ?, respRateBpm = ?
            WHERE deviceId = ? AND day = ? AND totalSleepMin IS NULL AND deepMin IS NULL AND remMin IS NULL
              AND lightMin IS NULL AND restingHr IS NULL AND avgHrv IS NULL AND spo2Pct IS NULL AND respRateBpm IS NULL
            """, arguments: [value["asleep_min"], value["deep_min"], value["rem_min"], value["core_min"],
                             whole("resting_hr"), value["hrv"], value["hrv"], value["spo2"], value["resp_rate"],
                             deviceId, day])
    }
}
