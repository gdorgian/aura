import Foundation
import GRDB

/// Adds the rows of another Noop database (a `.noopbak`'s SQLite, from this app or a fork) to a store
/// without removing or changing any row the store already has. Every table is keyed by device and
/// time or by a text id, so `INSERT OR IGNORE` keeps the store's row wherever both have one.
public enum BackupMerge {
    public struct Summary: Equatable, Sendable {
        public var rowsAdded = 0
        public var tablesMerged = 0
        /// Rows the backup held that the store already had, kept as they were.
        public var alreadyHere = 0
        /// What the backup held that this build has no place for, in the wearer's words.
        public var skipped: [String] = []
        /// The import as written down in the store's log.
        public var batch: ImportLog.Batch?
    }

    /// This install's own bookkeeping, not the wearer's history: migrations, sync cursors, scan and
    /// rescore caches, and the companion chat.
    static let skippedTables: Set<String> = [
        "grdb_migrations", "sqlite_sequence", "cursors",
        "dayScanFingerprint", "analysisInputRevision", "analysisDeviceRevision", "dayInputMemo",
        "coachMessage", "importBatch", "importBatchRange",
    ]

    /// Tables another Noop app keeps that Aura has no place for yet, named the way the wearer knows them.
    /// A table missing here is internal to that app and goes unmentioned.
    static let skippedLabels: [(prefix: String, label: String)] = [
        ("foodLog", "Food log"), ("foodCustom", "Your own foods"), ("bodyWeight", "Weight entries"),
        ("hevy", "Hevy workouts"), ("trainingWorkout", "Workouts"), ("trainingRoutine", "Training plans"),
        ("trainingProgram", "Training plans"), ("trainingSchedule", "Training plans"), ("trainingBlock", "Training plans"),
        ("ecgReading", "ECG readings"),
        ("whoopEnergy", "Energy estimates"), ("healthEnergy", "Energy estimates"), ("muscleRecovery", "Muscle recovery notes"),
        ("workoutElevation", "Workout elevation"), ("workoutRecording", "Recorded workouts"),
    ]

    /// A child row comes in only when its parent is in the store after the parents were merged, so a
    /// session both databases hold (kept from the store) never gains the backup's sets under an id
    /// that does not exist.
    static let parentFilters: [String: String] = [
        "liftSet": "sessionId IN (SELECT id FROM main.liftSession)",
        "liftProgramItem": "programId IN (SELECT id FROM main.liftProgram)",
        // Water from Health is kept as a day's drinks or, in an older backup, as one sum. A day the store already has
        // from Health keeps its own, so no drink is there twice.
        "logEntry": """
            NOT ((id LIKE 'h-water-%' OR id LIKE 'health-water-%') AND day IN (
                SELECT day FROM main.logEntry WHERE id LIKE 'h-water-%' OR id LIKE 'health-water-%'))
            """,
    ]

    /// Migration names in the database at `path` that this build does not have: the mark of a database
    /// written by another Noop build (a fork such as Forge). Its schema is that build's, so this build's
    /// migrator must never run on it; `importIntoFreshStore` copies its rows instead. Empty for this
    /// app's own databases, at any older version.
    public static func foreignMigrations(at path: String) throws -> [String] {
        let known = Set(WhoopStore.makeMigrator().migrations)
        // Read-write on purpose: a backup is a WAL-mode database, and a read-only open of one fails
        // ("unable to open database file") when its -shm is missing. Callers pass a staged copy.
        let queue = try DatabaseQueue(path: path)
        let applied = try queue.read { db -> [String] in
            guard try db.tableExists("grdb_migrations") else { return [] }
            return try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
        }
        return applied.filter { !known.contains($0) }
    }

    /// Builds a new database at `newPath` with this build's own schema, then adds the rows of the database
    /// at `backupPath`. However another build shaped its tables, the result is a database this build's
    /// migrator fully understands: whatever does not fit is left out, nothing fails to open. The backup's
    /// devices keep their status, so the strap that was active there is active here.
    public static func importIntoFreshStore(from backupPath: String, to newPath: String,
                                            source: String = "Noop backup", fileName: String? = nil) throws -> Summary {
        do {
            let queue = try DatabaseQueue(path: newPath)
            try WhoopStore.makeMigrator().migrate(queue)
            try queue.close()
        }
        return try merge(into: newPath, from: backupPath, backupDevicesWin: true,
                         log: (.fork, source, fileName))
    }

    /// Merges `backupPath` into the database at `storePath`, in one transaction, and writes the import
    /// down in the store's log under `source`.
    public static func merge(into storePath: String, from backupPath: String,
                             source: String = "Noop backup", fileName: String? = nil) throws -> Summary {
        try merge(into: storePath, from: backupPath, backupDevicesWin: false, log: (.backup, source, fileName))
    }

    /// `backupDevicesWin`: the store is new, so the backup's device rows replace the store's seed and the
    /// backup's active device stays active.
    private static func merge(into storePath: String, from backupPath: String, backupDevicesWin: Bool,
                              log: (kind: ImportLog.Kind, source: String, fileName: String?)) throws -> Summary {
        let queue = try DatabaseQueue(path: storePath)
        return try queue.writeWithoutTransaction { db in
            // ATTACH cannot run inside a transaction.
            try db.execute(sql: "ATTACH DATABASE ? AS bak", arguments: [backupPath])
            var summary = Summary()
            do {
                try db.inTransaction {
                    // Nothing else writes this file while it merges, so every row past these marks is the
                    // backup's, and the sources can be read off the rows themselves.
                    let before = try ImportLog.watermarks(db)
                    summary = try mergeTables(db, backupDevicesWin: backupDevicesWin)
                    summary.batch = try ImportLog.record(db, kind: log.kind, source: log.source, fileName: log.fileName,
                                                         before: before, skipped: summary.skipped,
                                                         alreadyHere: summary.alreadyHere)
                    // The revision tables are not copied, so every source that gained rows is stamped here;
                    // otherwise a window kept in memory as unchanged would stay so.
                    for deviceId in summary.batch?.deviceIds ?? [] {
                        try WhoopStore.markAnalysisDeviceChanged(db, deviceId: deviceId)
                    }
                    return .commit
                }
            } catch {
                try? db.execute(sql: "DETACH DATABASE bak")
                throw error
            }
            try db.execute(sql: "DETACH DATABASE bak")
            // A store in WAL mode keeps the merged pages in its -wal until a checkpoint; callers copy the
            // main file alone, so fold them in now.
            try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            return summary
        }
    }

    private static func mergeTables(_ db: Database, backupDevicesWin: Bool) throws -> Summary {
        let mainTables = Set(try String.fetchAll(db, sql: "SELECT name FROM main.sqlite_master WHERE type = 'table'"))
        let bakTables = Set(try String.fetchAll(db, sql: "SELECT name FROM bak.sqlite_master WHERE type = 'table'"))
        // Parents before the children that point at them.
        let tables = mainTables.intersection(bakTables).subtracting(skippedTables)
            .sorted { (parentFilters[$0] == nil ? 0 : 1, $0) < (parentFilters[$1] == nil ? 0 : 1, $1) }
        // One active device: if the store has one, a device from the backup comes in as paired.
        let storeHasActive = try Bool.fetchOne(db, sql: "SELECT 1 FROM main.pairedDevice WHERE status = 'active'") ?? false

        var summary = Summary()
        for table in tables {
            guard let columns = try sharedColumns(table, db) else { continue }
            let quoted = columns.map { "\"\($0)\"" }
            var select = quoted
            let devicesWin = backupDevicesWin && table == "pairedDevice"
            if table == "pairedDevice", storeHasActive, !devicesWin, let i = columns.firstIndex(of: "status") {
                select[i] = "CASE status WHEN 'active' THEN 'paired' ELSE status END"
            }
            // A backup from before v60 keeps full-day marks under a strap's id; they belong to the food log.
            if table == "foodDayMark", let i = columns.firstIndex(of: "deviceId") {
                select[i] = "'\(ForkData.logDevice)'"
            }
            let filter = parentFilters[table].map { " WHERE \($0)" } ?? ""
            let offered = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM bak.\"\(table)\"\(filter)") ?? 0
            try db.execute(sql: """
                INSERT OR \(devicesWin ? "REPLACE" : "IGNORE") INTO main."\(table)" (\(quoted.joined(separator: ", ")))
                SELECT \(select.joined(separator: ", ")) FROM bak."\(table)"\(filter)
                """)
            summary.rowsAdded += db.changesCount
            // Device records are the record's own bookkeeping, not history the wearer would count.
            if !devicesWin, table != "device", table != "pairedDevice" {
                summary.alreadyHere += max(0, offered - db.changesCount)
            }
            summary.tablesMerged += 1
        }
        // What another Noop app keeps in its own tables, carried into Aura's where Aura has a place for it.
        let carried = try ForkData.translate(db)
        var skipped: [String] = []
        for table in bakTables.subtracting(mainTables).sorted() {
            guard let label = skippedLabels.first(where: { table.hasPrefix($0.prefix) })?.label,
                  !skipped.contains(label), !carried.contains(label),
                  (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM bak.\"\(table)\"") ?? 0) > 0 else { continue }
            skipped.append(label)
        }
        summary.skipped = skipped
        // A new store seeds its own active device; when the backup brought an active one, that one stays
        // active and the seed steps back.
        if backupDevicesWin, tables.contains("pairedDevice") {
            try db.execute(sql: """
                UPDATE main.pairedDevice SET status = 'paired'
                WHERE status = 'active'
                  AND id NOT IN (SELECT id FROM bak.pairedDevice WHERE status = 'active')
                  AND EXISTS (SELECT 1 FROM bak.pairedDevice WHERE status = 'active')
                """)
        }
        return summary
    }

    /// The columns both databases have, or nil when the store needs a column the backup lacks (a
    /// NOT NULL column with no default), so the table is left as it is.
    private static func sharedColumns(_ table: String, _ db: Database) throws -> [String]? {
        let mainRows = try Row.fetchAll(db, sql: "SELECT name, \"notnull\", dflt_value FROM pragma_table_info(?, 'main')",
                                        arguments: [table])
        let bakNames = Set(try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info(?, 'bak')", arguments: [table]))
        var shared: [String] = []
        for row in mainRows {
            let name: String = row["name"]
            if bakNames.contains(name) {
                shared.append(name)
            } else if (row["notnull"] as Int) == 1, (row["dflt_value"] as String?) == nil {
                return nil
            }
        }
        return shared.isEmpty ? nil : shared
    }
}
