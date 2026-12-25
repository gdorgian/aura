import XCTest
import GRDB
@testable import WhoopStore

/// A database from another Noop build (DX) already has the columns, table drop and index that this
/// fork's v39-v49 make, under other ids. Opening it must not fail on "duplicate column" (tester 11-24).
final class ForkMigrationIdTests: XCTestCase {
    func testStoreOpensWhenForkStepsRanUnderOtherIds() async throws {
        let path = NSTemporaryDirectory() + "whoopstore-fork-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        do { _ = try await WhoopStore(path: path) }

        let ours = ["v39-ppg-burst-index", "v40-daily-skin-temp-absolute", "v41-drop-raw-imu-sample",
                    "v42-daily-sleep-hr-only", "v44-ppg-waveform-base-code", "v45-rr-source-index",
                    "v48-fitness-routine-plans", "v49-lift-set-kind"]
        let queue = try DatabaseQueue(path: path)
        try await queue.write { db in
            for id in ours { try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = ?", arguments: [id]) }
            try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v42-ppg-burst-index')")
        }
        try queue.close()

        let store = try await WhoopStore(path: path)
        let cols = try await store.columnNamesForTest(table: "ppgWaveformSample")
        XCTAssertTrue(cols.contains("burstIndex"))
        let liftCols = try await store.columnNamesForTest(table: "liftSet")
        XCTAssertTrue(liftCols.contains("setKind"))
    }
}
