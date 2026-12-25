import Foundation
import GRDB

// MARK: - v38 store: hourly Apple Health step counts
// An idempotent ON CONFLICT upsert keyed by the natural key (deviceId, ts), and
// a range read — all GRDB work via syncWrite/syncRead. `appleDaily.steps` already answers "how many
// steps that day"; this table answers "which HOURS were recorded", so the UI can show retroactively
// when the iPhone was off/dead/left behind (e.g. mid-hike) instead of a single flattened daily total.

extension WhoopStore {

    /// Upsert hourly Apple Health step counts. Idempotent by (deviceId, ts): re-importing the same
    /// hour overwrites its count rather than duplicating. Returns rows changed.
    @discardableResult
    public func upsertAppleStepHours(_ rows: [(ts: Int, steps: Int)], deviceId: String) async throws -> Int {
        try syncWrite { db in
            var n = 0
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO appleStepHour (deviceId, ts, steps)
                    VALUES (?, ?, ?)
                    ON CONFLICT(deviceId, ts) DO UPDATE SET
                        steps = excluded.steps
                    """, arguments: [deviceId, r.ts, r.steps])
                n += db.changesCount
            }
            return n
        }
    }

    /// Hourly step counts for a device over `[fromTs, toTs]` inclusive, oldest hour first.
    public func appleStepHours(deviceId: String, fromTs: Int, toTs: Int) async throws -> [(ts: Int, steps: Int)] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT ts, steps FROM appleStepHour
                WHERE deviceId = ? AND ts >= ? AND ts <= ?
                ORDER BY ts ASC
                """, arguments: [deviceId, fromTs, toTs])
                .map { (ts: $0["ts"], steps: $0["steps"]) }
        }
    }

    /// The hours a strap recorded nothing in while the phone counted steps, up to the strap's newest step reading: an
    /// hour after it may still be waiting to sync (live heart rate is stored before the strap's history). An hour with
    /// any reading of one of `strapIds` is the strap's, so no step counts twice.
    public func appleStepHours(deviceId: String, missedBy strapIds: [String],
                               fromTs: Int, toTs: Int) async throws -> [(ts: Int, steps: Int)] {
        guard !strapIds.isEmpty else { return [] }
        let ids = strapIds.map { _ in "?" }.joined(separator: ",")
        let missed = ["hrSample", "ppgHrSample", "stepSample"].map { table in
            "NOT EXISTS (SELECT 1 FROM \(table) s WHERE s.deviceId IN (\(ids)) AND s.ts >= a.ts AND s.ts < a.ts + 3600)"
        }.joined(separator: " AND ")
        return try syncRead { db in
            var worn: (first: Int, last: Int)?
            for id in strapIds {
                guard let first = try Int.fetchOne(db, sql: "SELECT MIN(ts) FROM stepSample WHERE deviceId = ?", arguments: [id]),
                      let last = try Int.fetchOne(db, sql: "SELECT MAX(ts) FROM stepSample WHERE deviceId = ?", arguments: [id])
                else { continue }
                worn = (min(worn?.first ?? first, first), max(worn?.last ?? last, last))
            }
            guard let span = worn else { return [] }
            // The strap's first day counts from its midnight, so its hours before the strap was put on are read too.
            let from = max(fromTs, span.first - 86_400), to = min(toTs, span.last - 3_600)
            guard from <= to else { return [] }
            var arguments: StatementArguments = [deviceId, from, to]
            for _ in 0..<3 { arguments += StatementArguments(strapIds) }
            return try Row.fetchAll(db, sql: """
                SELECT a.ts, a.steps FROM appleStepHour a
                WHERE a.deviceId = ? AND a.ts >= ? AND a.ts <= ? AND a.steps > 0 AND \(missed)
                ORDER BY a.ts ASC
                """, arguments: arguments)
                .map { (ts: $0["ts"], steps: $0["steps"]) }
        }
    }
}
