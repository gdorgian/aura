import Foundation
import GRDB

// MARK: - v52 store: the day log (Aura)
//
// One row per thing the wearer logged — a coffee, a glass of water, a sauna, a "no alcohol tonight",
// a mood. Everything the timeline and the journal show is read from here. Same idiom as the body log:
// plain Codable rows, raw `Row` decode, upserts keyed by id.

public struct LogEntryRow: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var deviceId: String
    /// Catalog id (`coffee`, `water`, `sauna`…) or a custom item's id.
    public var item: String
    /// The day the entry belongs to, "yyyy-MM-dd". Night items belong to the night they describe.
    public var day: String
    /// Unix seconds. Nil for an entry with no time, which lives on the day's shelf.
    public var start: Int?
    /// Unix seconds, for things that last (sauna, nap, ice bath).
    public var end: Int?
    public var amount: Double?
    /// "ml", "mg", "drinks", "min", "score"…
    public var unit: String?
    /// Yes or no, for yes/no items. A "no" is kept: insights need both sides.
    public var answer: Bool?
    /// tap · sheet · voice · text · svea · health · strap · widget · control · nfc · copy · journal · migration
    public var source: String
    public var note: String?
    /// Unix seconds.
    public var createdAt: Int
    public var editedAt: Int?

    public init(id: String, deviceId: String, item: String, day: String, start: Int? = nil, end: Int? = nil,
                amount: Double? = nil, unit: String? = nil, answer: Bool? = nil, source: String,
                note: String? = nil, createdAt: Int, editedAt: Int? = nil) {
        self.id = id
        self.deviceId = deviceId
        self.item = item
        self.day = day
        self.start = start
        self.end = end
        self.amount = amount
        self.unit = unit
        self.answer = answer
        self.source = source
        self.note = note
        self.createdAt = createdAt
        self.editedAt = editedAt
    }

    static func decode(_ row: Row) -> LogEntryRow {
        LogEntryRow(id: row["id"], deviceId: row["deviceId"], item: row["item"], day: row["day"],
                    start: row["start"], end: row["end"], amount: row["amount"], unit: row["unit"],
                    answer: (row["answer"] as Int?).map { $0 != 0 }, source: row["source"], note: row["note"],
                    createdAt: row["createdAt"], editedAt: row["editedAt"])
    }
}

extension WhoopStore {

    @discardableResult
    public func upsertLogEntries(_ rows: [LogEntryRow]) async throws -> Int {
        guard !rows.isEmpty else { return 0 }
        return try syncWrite { db in
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO logEntry (id, deviceId, item, day, start, end, amount, unit, answer, source,
                                          note, createdAt, editedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET item = excluded.item, day = excluded.day,
                        start = excluded.start, end = excluded.end, amount = excluded.amount,
                        unit = excluded.unit, answer = excluded.answer, source = excluded.source,
                        note = excluded.note, editedAt = excluded.editedAt
                    """, arguments: [r.id, r.deviceId, r.item, r.day, r.start, r.end, r.amount, r.unit,
                                     r.answer.map { $0 ? 1 : 0 }, r.source, r.note, r.createdAt, r.editedAt])
            }
            return rows.count
        }
    }

    /// Entries for the days `from...to` (inclusive, "yyyy-MM-dd"), in time order; untimed entries last.
    public func logEntries(deviceId: String, from: String, to: String) async throws -> [LogEntryRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM logEntry WHERE deviceId = ? AND day >= ? AND day <= ?
                ORDER BY day ASC, start IS NULL, start ASC, createdAt ASC, rowid ASC
                """, arguments: [deviceId, from, to]).map(LogEntryRow.decode)
        }
    }

    /// Only the entries of `items`, for the days `from...to`, in the same order. For a few items over years of
    /// history (cycle tracking), where reading every entry of every day would be wasted.
    public func logEntries(deviceId: String, items: Set<String>, from: String, to: String) async throws -> [LogEntryRow] {
        guard !items.isEmpty else { return [] }
        return try syncRead { db in
            let marks = Array(repeating: "?", count: items.count).joined(separator: ",")
            var args: [DatabaseValueConvertible] = [deviceId, from, to]
            args += items.sorted()
            return try Row.fetchAll(db, sql: """
                SELECT * FROM logEntry WHERE deviceId = ? AND day >= ? AND day <= ? AND item IN (\(marks))
                ORDER BY day ASC, start IS NULL, start ASC, createdAt ASC, rowid ASC
                """, arguments: StatementArguments(args)).map(LogEntryRow.decode)
        }
    }

    public func logEntries(deviceId: String, ids: [String]) async throws -> [LogEntryRow] {
        guard !ids.isEmpty else { return [] }
        return try syncRead { db in
            let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
            var args: [DatabaseValueConvertible] = [deviceId]
            args += ids
            return try Row.fetchAll(db, sql: "SELECT * FROM logEntry WHERE deviceId = ? AND id IN (\(marks))",
                                    arguments: StatementArguments(args)).map(LogEntryRow.decode)
        }
    }

    public func logEntryCount(deviceId: String) async throws -> Int {
        try syncRead { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM logEntry WHERE deviceId = ?", arguments: [deviceId]) ?? 0
        }
    }

    @discardableResult
    public func deleteLogEntries(ids: [String]) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        return try syncWrite { db in
            var removed = 0
            for id in ids {
                try db.execute(sql: "DELETE FROM logEntry WHERE id = ?", arguments: [id])
                removed += db.changesCount
            }
            return removed
        }
    }
}
