import Foundation
import GRDB
import SQLite3

extension WhoopStore {

    /// Tables whose rows are the strap's samples and events, trimmed to the chosen span. Each key starts with
    /// `(deviceId, ts)`, which `ResearchCopy` reads them by.
    static let researchStreamTables = ["hrSample", "rrInterval", "gravitySample", "sleepStateSample", "stepSample",
                                       "skinTempSample", "respSample", "spo2Sample", "v18AuxSample", "ppgHrSample",
                                       "event", "battery"]
    /// Small tables kept whole: the nights and days the app computed, and which strap wrote them.
    static let researchWholeTables = ["sleepSession", "dailyMetric", "device", "pairedDevice", "grdb_migrations"]

    /// A copy of this store for a sleep-detection report: the strap's samples and events from `since` on, the
    /// app's nights and days, and nothing else. Every other table (chats, journal, photos, workouts, logs) is
    /// there but empty: its rows are never read, so they cannot be in the file. Written to `url`, once, with no
    /// other file beside it; nothing is left there after a failure.
    ///
    /// `nonisolated`, so neither the store's own writes nor the caller's actor wait for it.
    public nonisolated func exportResearchCopy(to url: URL, since: Int) async throws {
        let clear = { for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        clear()
        do {
            let copy = ResearchCopy()
            defer { copy.close() }
            try copy.open(url.path, source: dbWriter.path)
            try copy.fill(since: since)
        } catch {
            clear()
            throw error
        }
    }

    /// About how large that copy will be, in bytes. The small tables are measured whole. Each stream is measured
    /// from short windows spread over the span, so the time does not grow with the store.
    public nonisolated func researchCopyBytes(since: Int) async throws -> Int64 {
        let sample = ResearchCopy()
        defer { sample.close() }
        try sample.open(":memory:", source: dbWriter.path)
        let bytes = try sample.estimate(since: since, now: Int(Date().timeIntervalSince1970))
        return min(bytes, await databaseFileSizeBytes() ?? bytes)
    }
}

/// A new database (`main`) filled from the store (`src`). SQLite is called directly because GRDB cannot pass
/// `SQLITE_OPEN_URI`, and only `mode=ro` attaches the store so that this connection is unable to write to it.
final class ResearchCopy {
    private var db: OpaquePointer?

    func open(_ target: String, source: String) throws {
        try check(sqlite3_open_v2(target, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_URI, nil))
        sqlite3_busy_timeout(db, 5_000)
        // Set before the store is attached: without a name these apply to every attached database. The
        // journal stays in memory and small, since a new file has no old pages to keep; Apple's SQLite ignores OFF.
        try run("PRAGMA journal_mode = MEMORY")
        try run("PRAGMA synchronous = OFF")
        try run("PRAGMA cache_size = -8000")
        // Apple's SQLite otherwise holds 80 MB of written pages in memory before it lets any go to the file.
        try run("PRAGMA cache_spill = 1000")
        try run("PRAGMA foreign_keys = OFF")
        // Rows go in as they are, also one that a later CHECK would refuse. `VACUUM` does the same.
        try run("PRAGMA ignore_check_constraints = ON")
        try run("ATTACH DATABASE ? AS src", [URL(fileURLWithPath: source).absoluteString + "?mode=ro"])
        for setting in ["page_size", "auto_vacuum", "application_id", "user_version"] {
            try run("PRAGMA main.\(setting) = \(try number("PRAGMA src.\(setting)"))")
        }
    }

    func close() {
        sqlite3_close_v2(db)
        db = nil
    }

    /// One read transaction, so the copy is one moment of the store. The app keeps writing meanwhile.
    func fill(since: Int) throws {
        try run("BEGIN")
        try create("'table'")
        // Before the rows: they arrive in key order, so an index grows at its end, while building one afterwards
        // sorts it in a temporary file or in memory.
        try create("'index'")
        for table in try wholeTables() { try copyWhole(table) }
        for table in try streamTables() {
            for device in try devices(in: table) {
                try run(Self.insert(table, columns: try columns(table), key: try key(table), since: since), [device])
            }
        }
        // After the rows, so that no trigger fires for them.
        try create("'view', 'trigger'")
        try run("COMMIT")
    }

    private static let windows = 240, windowSeconds = 60

    func estimate(since: Int, now: Int) throws -> Int64 {
        try run("BEGIN")
        try create("'table'")
        try create("'index'")
        for table in try wholeTables() { try copyWhole(table) }
        var bytes = try usedBytes()
        for table in try streamTables() {
            let columns = try columns(table), key = try key(table), name = Self.quoted(table)
            for device in try devices(in: table) {
                // A strap clock that ran wild writes future rows; they would stretch the span to decades.
                guard let first = try rows("SELECT min(ts) FROM src.\(name) WHERE deviceId = ? AND ts >= \(since)", [device]).first.flatMap(Int.init),
                      let last = try rows("SELECT max(ts) FROM src.\(name) WHERE deviceId = ? AND ts <= \(now + 86_400)", [device]).first.flatMap(Int.init),
                      last >= first else { continue }
                let before = try usedBytes()
                let span = last - first + 1, sampled = Self.windows * Self.windowSeconds
                if span <= sampled {
                    try run(Self.insert(table, columns: columns, key: key, since: first, before: last + 1), [device])
                    bytes += try usedBytes() - before
                } else {
                    for window in 0..<Self.windows {
                        let start = first + (span - Self.windowSeconds) * window / (Self.windows - 1)
                        try run(Self.insert(table, columns: columns, key: key, since: start, before: start + Self.windowSeconds), [device])
                    }
                    bytes += Int64(Double(try usedBytes() - before) * Double(span) / Double(sampled))
                }
                try run("DELETE FROM main.\(name)")
            }
        }
        try run("COMMIT")
        return bytes
    }

    /// The rows of one device in a span. By device, because the key of these tables is `(deviceId, ts, …)`: with
    /// `ts` alone SQLite would read the whole table.
    static func insert(_ table: String, columns: String, key: String, since: Int, before: Int? = nil) -> String {
        "INSERT INTO main.\(quoted(table)) (\(columns)) SELECT \(columns) FROM src.\(quoted(table)) "
            + "WHERE deviceId = ? AND ts >= \(since)" + (before.map { " AND ts < \($0)" } ?? "") + " ORDER BY \(key)"
    }

    /// `NOT INDEXED` keeps the order in which the rows were written.
    private func copyWhole(_ table: String) throws {
        let columns = try columns(table), name = Self.quoted(table)
        try run("INSERT INTO main.\(name) (\(columns)) SELECT \(columns) FROM src.\(name) NOT INDEXED")
    }

    private func create(_ types: String) throws {
        for sql in try rows("SELECT sql FROM src.sqlite_master WHERE type IN (\(types)) AND name NOT LIKE 'sqlite_%' AND sql IS NOT NULL ORDER BY rowid") {
            try run(sql)
        }
    }

    private func wholeTables() throws -> [String] { try existing(WhoopStore.researchWholeTables) }
    private func streamTables() throws -> [String] { try existing(WhoopStore.researchStreamTables) }

    private func existing(_ names: [String]) throws -> [String] {
        let tables = Set(try rows("SELECT name FROM main.sqlite_master WHERE type = 'table'"))
        return names.filter(tables.contains)
    }

    /// Each device id once, by one index lookup per device.
    private func devices(in table: String) throws -> [String] {
        let name = Self.quoted(table)
        return try rows("""
            WITH RECURSIVE d(id) AS (SELECT min(deviceId) FROM src.\(name)
              UNION ALL SELECT (SELECT min(deviceId) FROM src.\(name) WHERE deviceId > d.id) FROM d WHERE d.id IS NOT NULL)
            SELECT id FROM d WHERE id IS NOT NULL
            """)
    }

    /// `pragma_table_info` leaves out generated columns, which cannot be inserted.
    func columns(_ table: String) throws -> String {
        try rows("SELECT name FROM pragma_table_info(?)", [table]).map(Self.quoted).joined(separator: ", ")
    }

    func key(_ table: String) throws -> String {
        try rows("SELECT name FROM pragma_table_info(?) WHERE pk > 0 ORDER BY pk", [table]).map(Self.quoted).joined(separator: ", ")
    }

    private func usedBytes() throws -> Int64 {
        try Int64((number("PRAGMA main.page_count") - number("PRAGMA main.freelist_count")) * number("PRAGMA main.page_size"))
    }

    private static func quoted(_ name: String) -> String { "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    private func number(_ sql: String) throws -> Int { try rows(sql).first.flatMap(Int.init) ?? 0 }

    private func run(_ sql: String, _ arguments: [String] = []) throws { _ = try rows(sql, arguments) }

    /// Runs one statement and returns its first column. Only names and numbers come back this way; the rows
    /// themselves go from file to file inside SQLite.
    func rows(_ sql: String, _ arguments: [String] = []) throws -> [String] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil))
        for (i, argument) in arguments.enumerated() {
            try check(sqlite3_bind_text(statement, Int32(i + 1), argument, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)))
        }
        var found: [String] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return found }
            guard step == SQLITE_ROW else { try check(step); return found }
            if let text = sqlite3_column_text(statement, 0) { found.append(String(cString: text)) }
        }
    }

    private func check(_ code: Int32) throws {
        guard code != SQLITE_OK else { return }
        throw DatabaseError(resultCode: ResultCode(rawValue: code), message: db.map { String(cString: sqlite3_errmsg($0)) })
    }
}
