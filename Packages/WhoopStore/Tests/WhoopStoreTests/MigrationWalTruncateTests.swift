import XCTest
import GRDB
@testable import WhoopStore

/// An open that ran a migration leaves a truncated WAL; an open that migrated nothing leaves it as it was.
final class MigrationWalTruncateTests: XCTestCase {
    private func walSize(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size]) as? Int64) ?? -1
    }

    private func tempPath() -> String {
        NSTemporaryDirectory() + "whoopstore-wal-\(UUID().uuidString).sqlite"
    }

    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    func testOpenThatMigratesTruncatesTheWal() async throws {
        let path = tempPath()
        defer { remove(path) }
        // A store one migration behind, held open with committed pages still in its WAL.
        let migrator = WhoopStore.makeMigrator()
        let older = try DatabasePool(path: path)
        try migrator.migrate(older, upTo: migrator.migrations[migrator.migrations.count - 2])
        try await older.write { db in
            try db.execute(sql: "CREATE TABLE filler (x BLOB)")
            for _ in 0..<200 { try db.execute(sql: "INSERT INTO filler VALUES (zeroblob(4096))") }
        }
        XCTAssertGreaterThan(walSize(path), 0)

        let store = try await WhoopStore(path: path)

        XCTAssertEqual(walSize(path), 0, "the open ran the last migration, so the WAL is truncated")
        _ = store
        try older.close()
    }

    func testOpenThatMigratesNothingLeavesTheWal() async throws {
        let path = tempPath()
        defer { remove(path) }
        let first = try await WhoopStore(path: path)
        try await first.recordEvent(deviceId: "strap", ts: 1_700_000_000, kind: "TEST", payloadJSON: "{}")
        let before = walSize(path)
        XCTAssertGreaterThan(before, 0)

        let second = try await WhoopStore(path: path)

        XCTAssertEqual(walSize(path), before, "an up-to-date open must not checkpoint")
        _ = (first, second)
    }
}
