import Foundation
import GRDB

/// What each import added, so the wearer can see it and take it back.
///
/// An import only appends rows, and every table here is a rowid table that is never vacuumed in place, so
/// the rows one import added are a rowid range per table. The range alone is not enough on the live store,
/// where the strap writes at the same time: undo also requires a row's `deviceId` to be one the import
/// wrote, so a strap row that landed inside a range is never touched.
public enum ImportLog {
    public enum Kind: String, Codable, Sendable {
        /// An export file from another app or device.
        case file
        /// A Noop backup added to the record.
        case backup
        /// A backup from another Noop app, brought into a store with Aura's own schema.
        case fork
    }

    public struct Counts: Codable, Equatable, Sendable {
        public var nights = 0
        public var days = 0
        public var workouts = 0
        public var heartRate = 0
        public var other = 0
        public var total: Int { nights + days + workouts + heartRate + other }

        public init(nights: Int = 0, days: Int = 0, workouts: Int = 0, heartRate: Int = 0, other: Int = 0) {
            self.nights = nights; self.days = days; self.workouts = workouts; self.heartRate = heartRate; self.other = other
        }
    }

    public struct Batch: Equatable, Identifiable, Sendable {
        public let id: String
        public let kind: Kind
        public let source: String
        public let fileName: String?
        public let createdAt: Date
        public let earliest: Date?
        public let latest: Date?
        public let deviceIds: [String]
        public let counts: Counts
        /// What the file held that Aura has no place for yet, in the wearer's words ("Food log").
        public let skipped: [String]
        /// Rows the record already had, kept as they were.
        public let alreadyHere: Int
        public let undoneAt: Date?

        func with(alreadyHere: Int) -> Batch {
            Batch(id: id, kind: kind, source: source, fileName: fileName, createdAt: createdAt, earliest: earliest,
                  latest: latest, deviceIds: deviceIds, counts: counts, skipped: skipped, alreadyHere: alreadyHere,
                  undoneAt: undoneAt)
        }
    }

    /// Bookkeeping that is never an import's to add or remove.
    static let untracked: Set<String> = [
        "grdb_migrations", "sqlite_sequence", "cursors", "dayScanFingerprint",
        "analysisInputRevision", "analysisDeviceRevision", "dayInputMemo", "importBatch", "importBatchRange",
    ]

    /// The tables an import that writes under the strap's own id may claim: the summaries it writes, never
    /// the sample streams the strap is filling at the same moment.
    public static let summaryTables: Set<String> = [
        "dailyMetric", "sleepSession", "workout", "metricSeries", "journal", "appleDaily",
    ]

    /// The highest rowid in every table, taken before an import starts.
    public static func watermarks(_ db: Database) throws -> [String: Int64] {
        var marks: [String: Int64] = [:]
        for table in try trackedTables(db) {
            marks[table] = try Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM \"\(table)\"") ?? 0
        }
        return marks
    }

    /// Writes down what was added since `before`. `deviceIds` are the sources the import wrote; nil reads
    /// them from the added rows, which is only safe where nothing else wrote meanwhile (an offline copy).
    @discardableResult
    public static func record(_ db: Database, kind: Kind, source: String, fileName: String?,
                              before: [String: Int64], deviceIds: [String]? = nil,
                              onlyTables: Set<String>? = nil, skipped: [String] = [],
                              alreadyHere: Int = 0, fileSpan: ClosedRange<Date>? = nil) throws -> Batch {
        var ranges: [(table: String, from: Int64, to: Int64)] = []
        for table in try trackedTables(db) where onlyTables?.contains(table) ?? true {
            let after = try Int64.fetchOne(db, sql: "SELECT MAX(rowid) FROM \"\(table)\"") ?? 0
            let from = (before[table] ?? 0) + 1
            if after >= from { ranges.append((table, from, after)) }
        }
        var ids = deviceIds ?? []
        if deviceIds == nil {
            var found = Set<String>()
            for r in ranges where try hasDeviceId(r.table, db) {
                found.formUnion(try String.fetchAll(db, sql: """
                    SELECT DISTINCT deviceId FROM "\(r.table)" WHERE rowid BETWEEN ? AND ?
                    """, arguments: [r.from, r.to]))
            }
            ids = found.sorted()
        }
        var batch = try summarize(db, ranges: ranges, deviceIds: ids, kind: kind, source: source,
                                  fileName: fileName, skipped: skipped, alreadyHere: alreadyHere)
        if kind == .file, deviceIds != nil {
            // The file's own dates, not only those of its new rows: a day it repeated was updated in place.
            let from = fileSpan?.lowerBound ?? batch.earliest, to = fileSpan?.upperBound ?? batch.latest
            batch = batch.with(alreadyHere: try refreshed(db, before: before, deviceIds: ids, from: from, to: to))
        }
        try db.execute(sql: """
            INSERT INTO importBatch (id, kind, source, fileName, createdAt, earliest, latest, deviceIds, counts,
                                     skipped, alreadyHere)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [batch.id, kind.rawValue, source, fileName, Int(batch.createdAt.timeIntervalSince1970),
                             batch.earliest.map { Int($0.timeIntervalSince1970) },
                             batch.latest.map { Int($0.timeIntervalSince1970) },
                             json(ids), json(batch.counts), json(skipped), batch.alreadyHere])
        for r in ranges {
            try db.execute(sql: "INSERT INTO importBatchRange (batchId, tbl, fromRowid, toRowid) VALUES (?, ?, ?, ?)",
                           arguments: [batch.id, r.table, r.from, r.to])
        }
        return batch
    }

    /// Every import written down, newest first.
    public static func batches(_ db: Database) throws -> [Batch] {
        guard try db.tableExists("importBatch") else { return [] }
        return try Row.fetchAll(db, sql: "SELECT * FROM importBatch ORDER BY createdAt DESC").map { row in
            Batch(id: row["id"], kind: Kind(rawValue: row["kind"]) ?? .file, source: row["source"],
                  fileName: row["fileName"], createdAt: date(row["createdAt"])!,
                  earliest: date(row["earliest"]), latest: date(row["latest"]),
                  deviceIds: decode(row["deviceIds"]) ?? [], counts: decode(row["counts"]) ?? Counts(),
                  skipped: decode(row["skipped"]) ?? [], alreadyHere: row["alreadyHere"],
                  undoneAt: date(row["undoneAt"]))
        }
    }

    /// Removes the rows an import added and returns how many. Rows the record already had, rows other
    /// sources wrote, and rows of tables that carry no source are never touched. Scores over those sources
    /// are marked stale so they are worked out again without the removed rows.
    @discardableResult
    public static func undo(_ db: Database, batchId: String) throws -> Int {
        guard let row = try Row.fetchOne(db, sql: "SELECT deviceIds, undoneAt FROM importBatch WHERE id = ?",
                                         arguments: [batchId]),
              (row["undoneAt"] as Int?) == nil else { return 0 }
        let ids: [String] = decode(row["deviceIds"]) ?? []
        guard !ids.isEmpty else { return 0 }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ", ")
        var removed = 0
        for range in try Row.fetchAll(db, sql: "SELECT tbl, fromRowid, toRowid FROM importBatchRange WHERE batchId = ?",
                                      arguments: [batchId]) {
            let table: String = range["tbl"]
            guard try db.tableExists(table), try hasDeviceId(table, db) else { continue }
            try db.execute(sql: """
                DELETE FROM "\(table)" WHERE rowid BETWEEN ? AND ? AND deviceId IN (\(marks))
                """, arguments: StatementArguments([range["fromRowid"] as Int64, range["toRowid"] as Int64]) + StatementArguments(ids))
            removed += db.changesCount
        }
        // A reading's trace carries no source of its own; it goes with the reading it belonged to.
        if try db.tableExists("ecgReadingPacket") {
            try db.execute(sql: "DELETE FROM ecgReadingPacket WHERE readingId NOT IN (SELECT id FROM ecgReading)")
        }
        try db.execute(sql: "UPDATE importBatch SET undoneAt = ? WHERE id = ?",
                       arguments: [Int(Date().timeIntervalSince1970), batchId])
        for id in ids where try db.tableExists("analysisDeviceRevision") {
            try WhoopStore.markAnalysisDeviceChanged(db, deviceId: id)
        }
        return removed
    }

    /// For a file: the source's own days, nights and workouts inside the file's dates that were already here
    /// from an earlier import of it. Only that source writes under its ids, so these are what the file refreshed.
    private static func refreshed(_ db: Database, before: [String: Int64], deviceIds: [String],
                                  from: Date?, to: Date?) throws -> Int {
        guard let from, let to, !deviceIds.isEmpty else { return 0 }
        let lo = Int(from.timeIntervalSince1970), hi = Int(to.timeIntervalSince1970)
        let ids = deviceIds.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ", ")
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyy-MM-dd"
        var count = 0
        if let mark = before["dailyMetric"] {
            count += try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM dailyMetric WHERE rowid <= ? AND deviceId IN (\(ids)) AND day BETWEEN ? AND ?
                """, arguments: [mark, utc.string(from: from), utc.string(from: to)]) ?? 0
        }
        for (table, column) in [("sleepSession", "startTs"), ("workout", "startTs")] {
            guard let mark = before[table] else { continue }
            count += try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM \(table) WHERE rowid <= ? AND deviceId IN (\(ids)) AND \(column) BETWEEN ? AND ?
                """, arguments: [mark, lo, hi]) ?? 0
        }
        return count
    }

    // MARK: - Helpers

    private static func trackedTables(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
            .filter { !untracked.contains($0) && !$0.hasPrefix("sqlite_") }
    }

    private static func hasDeviceId(_ table: String, _ db: Database) throws -> Bool {
        try db.columns(in: table).contains { $0.name == "deviceId" }
    }

    private static func summarize(_ db: Database, ranges: [(table: String, from: Int64, to: Int64)],
                                  deviceIds: [String], kind: Kind, source: String, fileName: String?,
                                  skipped: [String], alreadyHere: Int) throws -> Batch {
        var counts = Counts()
        var earliest: Int?, latest: Int?
        func widen(_ low: Int?, _ high: Int?) {
            if let low { earliest = min(earliest ?? low, low) }
            if let high { latest = max(latest ?? high, high) }
        }
        let idList = deviceIds.isEmpty ? "''" : deviceIds.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ", ")
        for r in ranges {
            let sourced = try hasDeviceId(r.table, db)
            let filter = "rowid BETWEEN \(r.from) AND \(r.to)" + (sourced ? " AND deviceId IN (\(idList))" : "")
            let rows = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \"\(r.table)\" WHERE \(filter)") ?? 0
            guard rows > 0 else { continue }
            switch r.table {
            case "sleepSession":
                counts.nights += rows
                let span = try Row.fetchOne(db, sql: "SELECT MIN(startTs) lo, MAX(endTs) hi FROM sleepSession WHERE \(filter)")
                widen(span?["lo"], span?["hi"])
            case "dailyMetric":
                counts.days += try Int.fetchOne(db, sql: "SELECT COUNT(DISTINCT day) FROM dailyMetric WHERE \(filter)") ?? 0
                let span = try Row.fetchOne(db, sql: "SELECT MIN(day) lo, MAX(day) hi FROM dailyMetric WHERE \(filter)")
                widen(dayStart(span?["lo"]), dayStart(span?["hi"]).map { $0 + 86_399 })
            case "workout":
                counts.workouts += rows
                let span = try Row.fetchOne(db, sql: "SELECT MIN(startTs) lo, MAX(startTs) hi FROM workout WHERE \(filter)")
                widen(span?["lo"], span?["hi"])
            case "hrSample":
                counts.heartRate += rows
                let span = try Row.fetchOne(db, sql: "SELECT MIN(ts) lo, MAX(ts) hi FROM hrSample WHERE \(filter)")
                widen(span?["lo"], span?["hi"])
            default:
                counts.other += rows
            }
        }
        return Batch(id: UUID().uuidString, kind: kind, source: source, fileName: fileName, createdAt: Date(),
                     earliest: earliest.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                     latest: latest.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                     deviceIds: deviceIds, counts: counts, skipped: skipped, alreadyHere: alreadyHere, undoneAt: nil)
    }

    /// "2026-11-03" as the Unix second its UTC day starts; enough for a date range on a report.
    private static func dayStart(_ day: String?) -> Int? {
        guard let day else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
        return Int(date.timeIntervalSince1970)
    }

    private static func date(_ seconds: Int?) -> Date? { seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    private static func json<T: Encodable>(_ value: T) -> String {
        (try? String(data: JSONEncoder().encode(value), encoding: .utf8)) ?? "null"
    }

    private static func decode<T: Decodable>(_ text: String?) -> T? {
        text.flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
    }
}

extension WhoopStore {
    /// The highest rowid of every table, taken just before an import into the live store.
    public func importWatermarks() throws -> [String: Int64] {
        try syncRead { try ImportLog.watermarks($0) }
    }

    /// Records an import into the live store. `deviceIds` must be the sources the importer wrote: the strap
    /// may be writing at the same moment, and only these sources' rows are claimed.
    @discardableResult
    public func recordImport(kind: ImportLog.Kind, source: String, fileName: String?, before: [String: Int64],
                             deviceIds: [String], onlyTables: Set<String>? = nil, skipped: [String] = [],
                             fileSpan: ClosedRange<Date>? = nil) throws -> ImportLog.Batch {
        try syncWrite { try ImportLog.record($0, kind: kind, source: source, fileName: fileName, before: before,
                                            deviceIds: deviceIds, onlyTables: onlyTables, skipped: skipped,
                                            fileSpan: fileSpan) }
    }

    public func importBatches() throws -> [ImportLog.Batch] {
        try syncRead { try ImportLog.batches($0) }
    }

    @discardableResult
    public func undoImport(_ batchId: String) throws -> Int {
        try syncWrite { try ImportLog.undo($0, batchId: batchId) }
    }
}
