import XCTest
import SQLite3
import WhoopStore
@testable import NOOP_Staging

/// The database copy behind every backup: one consistent snapshot without free pages, with the online backup
/// API as the fallback.
final class DataBackupSnapshotTests: XCTestCase {
    private var dir: String!

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "snapshot-\(UUID().uuidString)/"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    private func exec(_ db: OpaquePointer?, _ sql: String) {
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
    }

    private func rows(_ path: String, _ sql: String) -> [String] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        var out: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "nil"
            }.joined(separator: ","))
        }
        return out
    }

    private func size(_ path: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.size] as? Int)
    }

    /// Every table's rows, in key order, as one string per table: equal strings are equal content.
    private func content(_ path: String) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for table in rows(path, "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name") {
            out[table] = rows(path, "SELECT * FROM \"\(table)\" ORDER BY rowid")
        }
        return out
    }

    /// A WAL store with deleted rows (free pages) and a delete still in the WAL, held open by a writer.
    private func makeStore() -> (path: String, writer: OpaquePointer?) {
        let path = dir + "store.sqlite"
        var db: OpaquePointer?
        sqlite3_open(path, &db)
        exec(db, "PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0")
        exec(db, "CREATE TABLE sample (id INTEGER PRIMARY KEY, day TEXT, payload BLOB); CREATE INDEX sample_day ON sample(day)")
        exec(db, "CREATE TABLE note (id INTEGER PRIMARY KEY, text TEXT)")
        exec(db, """
            BEGIN;
            WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 4000)
            INSERT INTO sample SELECT x, 'day' || (x % 30), randomblob(400) FROM n;
            INSERT INTO note VALUES (1, 'kept'), (2, 'also kept');
            COMMIT
            """)
        exec(db, "PRAGMA wal_checkpoint(TRUNCATE)")
        exec(db, "DELETE FROM sample WHERE id % 3 != 0")
        return (path, db)
    }

    func testSnapshotEqualsTheBackupAPICopyAndIsNotLarger() throws {
        let (store, writer) = makeStore()
        defer { sqlite3_close(writer) }
        let snapshot = dir + "snapshot.sqlite", apiCopy = dir + "api.sqlite"

        try DataBackup.snapshotDatabase(at: store, to: snapshot)
        try DataBackup.backupAPICopy(at: store, to: apiCopy)

        XCTAssertEqual(rows(snapshot, "PRAGMA integrity_check"), ["ok"])
        XCTAssertEqual(rows(apiCopy, "PRAGMA integrity_check"), ["ok"])
        XCTAssertEqual(rows(snapshot, "SELECT count(*) FROM sample"), ["1333"], "the delete still in the WAL is in the copy")
        XCTAssertEqual(content(snapshot), content(apiCopy))
        XCTAssertNil(DatabaseIntegrity.quickCheckFailure(atPath: snapshot))
        XCTAssertLessThanOrEqual(try size(snapshot), try size(apiCopy))
        XCTAssertLessThan(try size(snapshot), try size(apiCopy), "free pages are left out")
    }

    func testAWriteInProgressIsNotInTheSnapshot() throws {
        let (store, writer) = makeStore()
        defer { sqlite3_close(writer) }
        exec(writer, "BEGIN; INSERT INTO note VALUES (3, 'not committed')")
        let snapshot = dir + "snapshot.sqlite"

        try DataBackup.snapshotDatabase(at: store, to: snapshot)

        XCTAssertEqual(rows(snapshot, "SELECT count(*) FROM note"), ["2"])
        exec(writer, "ROLLBACK")
    }

    func testAFailedVacuumCopyFallsBackToTheBackupAPI() throws {
        let (store, writer) = makeStore()
        defer { sqlite3_close(writer) }
        // A file already at the destination makes the vacuum copy refuse; the snapshot must still be made.
        let snapshot = dir + "snapshot.sqlite"
        FileManager.default.createFile(atPath: snapshot, contents: Data("not a database".utf8))
        XCTAssertFalse(DataBackup.vacuumCopy(at: store, to: snapshot))

        try DataBackup.snapshotDatabase(at: store, to: snapshot)

        XCTAssertEqual(rows(snapshot, "PRAGMA integrity_check"), ["ok"])
        XCTAssertEqual(rows(snapshot, "SELECT count(*) FROM sample"), ["1333"])
    }
}
