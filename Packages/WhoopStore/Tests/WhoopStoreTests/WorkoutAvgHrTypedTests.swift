import XCTest
import GRDB
@testable import WhoopStore

/// v63: a workout's average heart rate typed by the wearer (`WorkoutRow.avgHrTyped`).
final class WorkoutAvgHrTypedTests: XCTestCase {
    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    private func path(_ name: String) -> String {
        NSTemporaryDirectory() + "whoopstore-avghrtyped-\(name)-\(UUID().uuidString).sqlite"
    }

    private func row(start: Int, avgHr: Int?, typed: Bool?, kcalTyped: Bool? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Running", source: "manual", durationS: 1_800,
                   energyKcal: 300, avgHr: avgHr, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil, kcalTyped: kcalTyped, avgHrTyped: typed)
    }

    /// A typed average reads back typed; an estimate reads back nil; an upsert of the same key without the
    /// flag clears it; a flag with no average is not stored. The calories flag is independent.
    func testUpsertStoresAndClearsTheFlag() async throws {
        let p = path("upsert"); defer { remove(p) }
        let store = try await WhoopStore(path: p)
        _ = try await store.upsertWorkouts([row(start: 1_000, avgHr: 152, typed: true),
                                            row(start: 5_000, avgHr: 140, typed: nil, kcalTyped: true),
                                            row(start: 9_000, avgHr: nil, typed: true)], deviceId: "d")
        var rows = try await store.workouts(deviceId: "d", from: 0, to: 20_000, limit: 10)
        XCTAssertEqual(rows.map(\.avgHrTyped), [true, nil, nil])
        XCTAssertEqual(rows.map(\.kcalTyped), [nil, true, nil])
        XCTAssertEqual(rows.first?.avgHr, 152)

        _ = try await store.upsertWorkouts([row(start: 1_000, avgHr: 140, typed: nil)], deviceId: "d")
        rows = try await store.workouts(deviceId: "d", from: 0, to: 2_000, limit: 10)
        XCTAssertEqual(rows.map(\.avgHrTyped), [nil])
    }

    /// A store from before v63 gains the column; its rows read as not typed and keep their average.
    func testMigratesAStoreFromV62() async throws {
        let p = path("v62"); defer { remove(p) }
        do {
            let queue = try DatabaseQueue(path: p)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v62-workout-kcal-typed")
            try await queue.write { db in
                XCTAssertFalse(try db.columns(in: "workout").contains { $0.name == "avgHrTyped" })
                try db.execute(sql: """
                    INSERT INTO workout (deviceId, startTs, endTs, sport, source, avgHr, kcalTyped)
                    VALUES ('d', 1000, 2800, 'Running', 'manual', 148, 1)
                    """)
            }
            try queue.close()
        }
        let store = try await WhoopStore(path: p)
        let rows = try await store.workouts(deviceId: "d", from: 0, to: 5_000, limit: 10)
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].avgHrTyped)
        XCTAssertEqual(rows[0].avgHr, 148)
        XCTAssertEqual(rows[0].kcalTyped, true, "the v62 mark is untouched")
    }

    /// A backup carries the flag through a restore into a new store and through a merge.
    func testBackupRoundTripKeepsTheFlag() async throws {
        let bakPath = path("bak"), freshPath = path("fresh"), storePath = path("store")
        defer { remove(bakPath); remove(freshPath); remove(storePath) }
        do {
            let bak = try await WhoopStore(path: bakPath)
            _ = try await bak.upsertWorkouts([row(start: 1_000, avgHr: 152, typed: true),
                                              row(start: 5_000, avgHr: 140, typed: nil)], deviceId: "d")
        }
        _ = try BackupMerge.importIntoFreshStore(from: bakPath, to: freshPath)
        let fresh = try await WhoopStore(path: freshPath)
        var rows = try await fresh.workouts(deviceId: "d", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(rows.map(\.avgHrTyped), [true, nil])

        do { _ = try await WhoopStore(path: storePath) }
        _ = try BackupMerge.merge(into: storePath, from: bakPath)
        let merged = try await WhoopStore(path: storePath)
        rows = try await merged.workouts(deviceId: "d", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(rows.map(\.avgHrTyped), [true, nil])
    }

    /// A backup written before v63 has no column: it restores, and its rows read as not typed.
    func testBackupFromBeforeV63Restores() async throws {
        let bakPath = path("oldbak"), freshPath = path("oldfresh")
        defer { remove(bakPath); remove(freshPath) }
        do {
            let bak = try DatabaseQueue(path: bakPath)
            try WhoopStore.makeMigrator().migrate(bak, upTo: "v62-workout-kcal-typed")
            try await bak.write { db in
                try db.execute(sql: """
                    INSERT INTO workout (deviceId, startTs, endTs, sport, source, energyKcal, avgHr, kcalTyped)
                    VALUES ('d', 1000, 2800, 'Running', 'manual', 250, 148, 1)
                    """)
            }
            try bak.close()
        }
        let summary = try BackupMerge.importIntoFreshStore(from: bakPath, to: freshPath)
        XCTAssertGreaterThan(summary.rowsAdded, 0)
        let fresh = try await WhoopStore(path: freshPath)
        let rows = try await fresh.workouts(deviceId: "d", from: 0, to: 5_000, limit: 10)
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].avgHrTyped)
        XCTAssertEqual(rows[0].avgHr, 148)
        XCTAssertEqual(rows[0].kcalTyped, true)
    }

    /// A row encoded by a build without the field (a pending live session) still decodes, also one
    /// written before v62 without either flag.
    func testRowEncodedWithoutTheFieldDecodes() throws {
        let v62 = #"{"startTs":1000,"endTs":2800,"sport":"Running","source":"manual","avgHr":148,"kcalTyped":true}"#
        let a = try JSONDecoder().decode(WorkoutRow.self, from: Data(v62.utf8))
        XCTAssertNil(a.avgHrTyped)
        XCTAssertEqual(a.kcalTyped, true)
        XCTAssertEqual(a.avgHr, 148)
        let older = #"{"startTs":1000,"endTs":2800,"sport":"Running","source":"manual","avgHr":148}"#
        let b = try JSONDecoder().decode(WorkoutRow.self, from: Data(older.utf8))
        XCTAssertNil(b.avgHrTyped)
        XCTAssertNil(b.kcalTyped)
    }

    /// The round trip of the new field through JSON (a pending save written by this build).
    func testRowEncodesTheField() throws {
        let r = row(start: 1_000, avgHr: 152, typed: true)
        let back = try JSONDecoder().decode(WorkoutRow.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(back, r)
    }

    // MARK: - The sheet's rule

    func testSheetRule() {
        XCTAssertEqual(WorkoutRow.avgHrTypedAfterEdit(initialText: "", currentText: "150", wasTyped: nil), true)
        XCTAssertNil(WorkoutRow.avgHrTypedAfterEdit(initialText: "138", currentText: "138", wasTyped: nil),
                     "the strap's figure shown and saved untouched stays the strap's")
        XCTAssertEqual(WorkoutRow.avgHrTypedAfterEdit(initialText: "150", currentText: "150", wasTyped: true), true,
                       "editing other fields keeps the mark")
        XCTAssertEqual(WorkoutRow.avgHrTypedAfterEdit(initialText: "138", currentText: "145", wasTyped: nil), true)
        XCTAssertNil(WorkoutRow.avgHrTypedAfterEdit(initialText: "150", currentText: "", wasTyped: true),
                     "emptying the field lets the strap's figure fill it again")
    }
}
