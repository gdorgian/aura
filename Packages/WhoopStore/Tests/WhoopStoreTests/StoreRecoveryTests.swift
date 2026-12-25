import XCTest
import GRDB
@testable import WhoopStore

/// A store built by another Noop build (a fork) must never stop Aura from opening its record.
final class StoreRecoveryTests: XCTestCase {
    private var dirs: [URL] = []

    override func tearDown() {
        for dir in dirs { try? FileManager.default.removeItem(at: dir) }
        dirs = []
    }

    /// A migrated store in its own folder, with `sql` run on it.
    private func makeStore(_ sql: String) async throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("noop-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dirs.append(dir)
        let path = dir.appendingPathComponent("whoop.sqlite").path
        _ = try await WhoopStore(path: path)
        try await DatabaseQueue(path: path).write { db in try db.execute(sql: sql) }
        return path
    }

    private func value<T: DatabaseValueConvertible>(_ sql: String, at path: String) throws -> T? {
        try DatabaseQueue(path: path).read { db in try T.fetchOne(db, sql: sql) }
    }

    private let forkDevice = """
        INSERT INTO pairedDevice (id, brand, model, sourceKind, capabilities, status, addedAt, lastSeenAt)
        VALUES ('whoop-fork', 'WHOOP', 'MG', 'strap', '[]', 'active', 0, 0);
        UPDATE pairedDevice SET status = 'paired' WHERE id <> 'whoop-fork';
        """

    func testOwnStoreHasNoForeignMigrationsAndAForkStoreDoes() async throws {
        let own = try await makeStore("")
        XCTAssertEqual(try BackupMerge.foreignMigrations(at: own), [])

        let fork = try await makeStore("INSERT INTO grdb_migrations (identifier) VALUES ('v42-fork-only');")
        XCTAssertEqual(try BackupMerge.foreignMigrations(at: fork), ["v42-fork-only"])
    }

    func testAnUnpackedBackupWithoutItsSidecarsIsStillChecked() async throws {
        // A `.noopbak` holds the main file of a WAL database and nothing else; a read-only open of that fails,
        // which once made a Forge backup pass as one of ours.
        let fork = try await makeStore("INSERT INTO grdb_migrations (identifier) VALUES ('v42-fork-only');")
        let unpacked = (fork as NSString).deletingLastPathComponent + "/unpacked.sqlite"
        try FileManager.default.copyItem(atPath: fork, toPath: unpacked)

        XCTAssertEqual(try BackupMerge.foreignMigrations(at: unpacked), ["v42-fork-only"])
    }

    func testFreshStoreKeepsTheBackupsRowsAndItsActiveStrap() async throws {
        let fork = try await makeStore(forkDevice + """
            INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('whoop-fork', 1, 61), ('whoop-fork', 2, 62);
            INSERT INTO grdb_migrations (identifier) VALUES ('v42-fork-only');
            """)
        let fresh = (fork as NSString).deletingLastPathComponent + "/fresh.sqlite"

        _ = try BackupMerge.importIntoFreshStore(from: fork, to: fresh)

        XCTAssertEqual(try value("SELECT COUNT(*) FROM hrSample WHERE deviceId = 'whoop-fork'", at: fresh), 2)
        XCTAssertEqual(try value("SELECT group_concat(id) FROM pairedDevice WHERE status = 'active'", at: fresh),
                       "whoop-fork", "the strap that was active in the backup stays the active one")
        XCTAssertEqual(try BackupMerge.foreignMigrations(at: fresh), [], "only this build's schema")
    }

    func testAStoreTheMigratorCannotApplyIsRebuiltWithItsRows() async throws {
        // Forget `v1` so the migrator re-runs it and hits `table "device" already exists`, the same kind of
        // schema error a fork's table causes (12.2.1 hit `duplicate column name: burstIndex`).
        let path = try await makeStore("""
            INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', 1, 70);
            DELETE FROM grdb_migrations WHERE identifier = 'v1';
            """)

        let store = try await WhoopStore(path: path)

        let tables = try await store.tableNames()
        XCTAssertTrue(tables.contains("hrSample"))
        XCTAssertEqual(try value("SELECT bpm FROM hrSample WHERE ts = 1", at: path), 70, "the row came across")
        let report = try XCTUnwrap(StoreRecovery.pending(beside: path))
        XCTAssertTrue(report.reason.contains("already exists"), report.reason)
        XCTAssertGreaterThan(report.rowsKept ?? 0, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: report.setAsidePath), "the old file is kept")

        StoreRecovery.dismiss(beside: path)
        XCTAssertNil(StoreRecovery.pending(beside: path))
    }
}
