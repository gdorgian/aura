import XCTest
import GRDB
@testable import WhoopStore

/// Coming from Noop adds a backup's history to the store: the store's rows always stay as they were.
final class BackupMergeTests: XCTestCase {
    private var paths: [String] = []

    override func tearDown() {
        let fm = FileManager.default
        for path in paths {
            for suffix in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: path + suffix) }
        }
        paths = []
    }

    /// A migrated store at a fresh path, with `sql` run on it.
    private func makeStore(_ sql: String) async throws -> String {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("noop-merge-\(UUID().uuidString).sqlite").path
        paths.append(path)
        _ = try await WhoopStore(path: path)
        try await DatabaseQueue(path: path).write { db in try db.execute(sql: sql) }
        return path
    }

    private func value<T: DatabaseValueConvertible>(_ sql: String, at path: String) throws -> T? {
        try DatabaseQueue(path: path).read { db in try T.fetchOne(db, sql: sql) }
    }

    private func device(_ id: String, status: String) -> String {
        "INSERT INTO pairedDevice (id, brand, model, sourceKind, capabilities, status, addedAt, lastSeenAt) "
            + "VALUES ('\(id)', 'WHOOP', '5.0', 'strap', '[]', '\(status)', 0, 0);"
    }

    func testAddsBackupHistoryAndKeepsTheStoresRows() async throws {
        let store = try await makeStore("""
            INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 100, 60);
            INSERT INTO dailyMetric (deviceId, day, recovery) VALUES ('my-whoop-noop', '2026-11-29', 80);
            """)
        let backup = try await makeStore("""
            INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 100, 99), ('my-whoop', 50, 55);
            INSERT INTO dailyMetric (deviceId, day, recovery) VALUES
                ('my-whoop-noop', '2026-11-29', 10), ('my-whoop-noop', '2026-10-01', 70);
            """)

        let summary = try BackupMerge.merge(into: store, from: backup)

        XCTAssertEqual(summary.rowsAdded, 2)
        XCTAssertEqual(try value("SELECT bpm FROM hrSample WHERE ts = 100", at: store), 60, "the store's sample wins")
        XCTAssertEqual(try value("SELECT bpm FROM hrSample WHERE ts = 50", at: store), 55, "the older sample comes in")
        XCTAssertEqual(try value("SELECT recovery FROM dailyMetric WHERE day = '2026-11-29'", at: store), 80)
        XCTAssertEqual(try value("SELECT recovery FROM dailyMetric WHERE day = '2026-10-01'", at: store), 70)
    }

    func testWaterFromHealthIsNeverMergedOntoADayThatHasIt() async throws {
        func row(_ id: String, _ day: String, _ ml: Int) -> String {
            "INSERT INTO logEntry (id, deviceId, item, day, amount, unit, source, createdAt) "
                + "VALUES ('\(id)', 'noop-log', 'water', '\(day)', \(ml), 'ml', 'health', 0);"
        }
        let store = try await makeStore(row("h-water-water-A", "2026-12-20", 250) + row("h-water-coffee-B", "2026-12-20", 200))
        let backup = try await makeStore(row("health-water-2026-12-20", "2026-12-20", 450) + row("health-water-2026-10-01", "2026-10-01", 900)
            + row("water-own", "2026-12-20", 330))

        XCTAssertEqual(try BackupMerge.merge(into: store, from: backup).rowsAdded, 2)

        XCTAssertEqual(try value("SELECT SUM(amount) FROM logEntry WHERE day = '2026-12-20' AND id LIKE 'h%-water-%'", at: store), 450.0)
        XCTAssertEqual(try value("SELECT amount FROM logEntry WHERE id = 'water-own'", at: store), 330.0, "Aura's own drink comes in")
        XCTAssertEqual(try value("SELECT amount FROM logEntry WHERE day = '2026-10-01'", at: store), 900.0, "an older day comes in as its sum")
    }

    func testMergingTheSameBackupTwiceAddsNothing() async throws {
        let store = try await makeStore("")
        let backup = try await makeStore("INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 50);")

        XCTAssertEqual(try BackupMerge.merge(into: store, from: backup).rowsAdded, 1)
        XCTAssertEqual(try BackupMerge.merge(into: store, from: backup).rowsAdded, 0)
    }

    func testMergedRowsAreInTheMainFileAlone() async throws {
        // The app copies only the main file into place, so nothing may stay behind in the -wal.
        // `WhoopStore` opens a `DatabasePool`, so the store is already in WAL mode.
        let store = try await makeStore("")
        let backup = try await makeStore("INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 7, 70);")

        _ = try BackupMerge.merge(into: store, from: backup)

        let copy = store + "-copy.sqlite"
        paths.append(copy)
        try FileManager.default.copyItem(atPath: store, toPath: copy)
        XCTAssertEqual(try value("SELECT bpm FROM hrSample WHERE ts = 7", at: copy), 70)
    }

    func testBackupDeviceComesInPairedWhenTheStoreHasAnActiveOne() async throws {
        let store = try await makeStore(device("whoop-a", status: "active"))
        let backup = try await makeStore(device("whoop-b", status: "active"))

        _ = try BackupMerge.merge(into: store, from: backup)

        XCTAssertEqual(try value("SELECT status FROM pairedDevice WHERE id = 'whoop-a'", at: store), "active")
        XCTAssertEqual(try value("SELECT status FROM pairedDevice WHERE id = 'whoop-b'", at: store), "paired")
        // A fresh store seeds its own active `my-whoop`; only the merge's rows are checked.
        XCTAssertEqual(try value("SELECT COUNT(*) FROM pairedDevice WHERE status = 'active' AND id <> 'my-whoop'",
                                 at: store), 1)
    }

    func testSetsOfASessionTheStoreKeptAreLeftOut() async throws {
        // Same workout in both (one deviceId/startTs/sport), under different ids: the store's session stays,
        // so the backup's sets for it would point at nothing.
        let store = try await makeStore("""
            INSERT INTO liftSession (id, deviceId, startTs, sport) VALUES ('s-store', 'my-whoop', 10, 'lift');
            """)
        let backup = try await makeStore("""
            INSERT INTO liftSession (id, deviceId, startTs, sport) VALUES
                ('s-dup', 'my-whoop', 10, 'lift'), ('s-new', 'my-whoop', 20, 'lift');
            INSERT INTO liftSet (id, deviceId, sessionId, ord, exercise, setIndex) VALUES
                ('x1', 'my-whoop', 's-dup', 0, 'Squat', 0), ('x2', 'my-whoop', 's-new', 0, 'Bench', 0);
            """)

        _ = try BackupMerge.merge(into: store, from: backup)

        XCTAssertEqual(try value("SELECT COUNT(*) FROM liftSession", at: store), 2)
        XCTAssertEqual(try value("SELECT group_concat(id) FROM liftSet", at: store), "x2")
    }

    func testBookkeepingAndForkOnlyTablesAreLeftAlone() async throws {
        let store = try await makeStore("")
        let backup = try await makeStore("""
            CREATE TABLE foodLogEntry (id TEXT PRIMARY KEY);
            INSERT INTO foodLogEntry (id) VALUES ('f');
            INSERT INTO grdb_migrations (identifier) VALUES ('v99-fork-only');
            """)

        _ = try BackupMerge.merge(into: store, from: backup)

        let tables = try await DatabaseQueue(path: store).read { db in
            try Set(String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'"))
        }
        XCTAssertFalse(tables.contains("foodLogEntry"))
        XCTAssertEqual(try value("SELECT COUNT(*) FROM grdb_migrations WHERE identifier = 'v99-fork-only'", at: store), 0)
    }
}
