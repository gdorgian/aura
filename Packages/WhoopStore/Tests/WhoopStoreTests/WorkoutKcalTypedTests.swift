import XCTest
import GRDB
@testable import WhoopStore

/// v62: a workout's calories typed by the wearer (`WorkoutRow.kcalTyped`).
final class WorkoutKcalTypedTests: XCTestCase {
    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    private func path(_ name: String) -> String {
        NSTemporaryDirectory() + "whoopstore-kcaltyped-\(name)-\(UUID().uuidString).sqlite"
    }

    private func row(start: Int, kcal: Double?, typed: Bool?, avgHr: Int? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 1_800, sport: "Running", source: "manual", durationS: 1_800,
                   energyKcal: kcal, avgHr: avgHr, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil,
                   notes: nil, steps: nil, kcalTyped: typed, avgHrTyped: nil)
    }

    /// A typed row reads back typed; an estimate reads back nil; an upsert of the same key without the
    /// flag clears it; a flag with no calories is not stored.
    func testUpsertStoresAndClearsTheFlag() async throws {
        let p = path("upsert"); defer { remove(p) }
        let store = try await WhoopStore(path: p)
        _ = try await store.upsertWorkouts([row(start: 1_000, kcal: 420, typed: true),
                                            row(start: 5_000, kcal: 300, typed: nil),
                                            row(start: 9_000, kcal: nil, typed: true)], deviceId: "d")
        var rows = try await store.workouts(deviceId: "d", from: 0, to: 20_000, limit: 10)
        XCTAssertEqual(rows.map(\.kcalTyped), [true, nil, nil])
        XCTAssertEqual(rows.first?.energyKcal, 420)

        _ = try await store.upsertWorkouts([row(start: 1_000, kcal: 300, typed: nil)], deviceId: "d")
        rows = try await store.workouts(deviceId: "d", from: 0, to: 2_000, limit: 10)
        XCTAssertEqual(rows.map(\.kcalTyped), [nil])
    }

    /// A store from before v62 gains the column; its rows read as not typed and keep their calories.
    func testMigratesAStoreFromV61() async throws {
        let p = path("v61"); defer { remove(p) }
        do {
            let queue = try DatabaseQueue(path: p)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v61-time-zone-history")
            try await queue.write { db in
                XCTAssertFalse(try db.columns(in: "workout").contains { $0.name == "kcalTyped" })
                try db.execute(sql: """
                    INSERT INTO workout (deviceId, startTs, endTs, sport, source, energyKcal)
                    VALUES ('d', 1000, 2800, 'Running', 'manual', 250)
                    """)
            }
            try queue.close()
        }
        let store = try await WhoopStore(path: p)
        let rows = try await store.workouts(deviceId: "d", from: 0, to: 5_000, limit: 10)
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].kcalTyped)
        XCTAssertEqual(rows[0].energyKcal, 250)
    }

    /// A backup carries the flag through a restore into a new store and through a merge.
    func testBackupRoundTripKeepsTheFlag() async throws {
        let bakPath = path("bak"), freshPath = path("fresh"), storePath = path("store")
        defer { remove(bakPath); remove(freshPath); remove(storePath) }
        do {
            let bak = try await WhoopStore(path: bakPath)
            _ = try await bak.upsertWorkouts([row(start: 1_000, kcal: 420, typed: true),
                                              row(start: 5_000, kcal: 300, typed: nil)], deviceId: "d")
        }
        _ = try BackupMerge.importIntoFreshStore(from: bakPath, to: freshPath)
        let fresh = try await WhoopStore(path: freshPath)
        var rows = try await fresh.workouts(deviceId: "d", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(rows.map(\.kcalTyped), [true, nil])

        do { _ = try await WhoopStore(path: storePath) }
        _ = try BackupMerge.merge(into: storePath, from: bakPath)
        let merged = try await WhoopStore(path: storePath)
        rows = try await merged.workouts(deviceId: "d", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(rows.map(\.kcalTyped), [true, nil])
    }

    /// A backup written before v62 has no column: it restores, and its rows read as not typed.
    func testBackupFromBeforeV62Restores() async throws {
        let bakPath = path("oldbak"), freshPath = path("oldfresh")
        defer { remove(bakPath); remove(freshPath) }
        do {
            let bak = try DatabaseQueue(path: bakPath)
            try WhoopStore.makeMigrator().migrate(bak, upTo: "v61-time-zone-history")
            try await bak.write { db in
                try db.execute(sql: """
                    INSERT INTO workout (deviceId, startTs, endTs, sport, source, energyKcal)
                    VALUES ('d', 1000, 2800, 'Running', 'manual', 250)
                    """)
            }
            try bak.close()
        }
        let summary = try BackupMerge.importIntoFreshStore(from: bakPath, to: freshPath)
        XCTAssertGreaterThan(summary.rowsAdded, 0)
        let fresh = try await WhoopStore(path: freshPath)
        let rows = try await fresh.workouts(deviceId: "d", from: 0, to: 5_000, limit: 10)
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].kcalTyped)
        XCTAssertEqual(rows[0].energyKcal, 250)
    }

    /// A row encoded by a build without the field (a pending live session) still decodes.
    func testRowEncodedWithoutTheFieldDecodes() throws {
        let json = #"{"startTs":1000,"endTs":2800,"sport":"Running","source":"manual","energyKcal":250}"#
        let decoded = try JSONDecoder().decode(WorkoutRow.self, from: Data(json.utf8))
        XCTAssertNil(decoded.kcalTyped)
        XCTAssertEqual(decoded.energyKcal, 250)
    }

    // MARK: - The sheet's rule

    func testNewWorkoutIsTypedOnlyWithAValue() {
        XCTAssertEqual(WorkoutRow.kcalTypedAfterEdit(initialText: "", currentText: "350", wasTyped: nil), true)
        XCTAssertNil(WorkoutRow.kcalTypedAfterEdit(initialText: "", currentText: "  ", wasTyped: nil))
    }

    /// An estimate shown in the field and saved untouched stays an estimate.
    func testUntouchedEstimateStaysUntyped() {
        XCTAssertNil(WorkoutRow.kcalTypedAfterEdit(initialText: "312", currentText: "312", wasTyped: nil))
    }

    /// Editing other fields of a typed session keeps the flag.
    func testUntouchedTypedValueKeepsTheFlag() {
        XCTAssertEqual(WorkoutRow.kcalTypedAfterEdit(initialText: "500", currentText: "500", wasTyped: true), true)
    }

    func testChangingTheFieldMarksIt() {
        XCTAssertEqual(WorkoutRow.kcalTypedAfterEdit(initialText: "312", currentText: "400", wasTyped: nil), true)
    }

    /// Clearing the field clears the flag, so an estimate may fill the row again.
    func testClearingTheFieldClearsTheFlag() {
        XCTAssertNil(WorkoutRow.kcalTypedAfterEdit(initialText: "500", currentText: "", wasTyped: true))
    }
}
