import XCTest
import GRDB
@testable import WhoopStore

/// v59: days marked as logged in full, and weigh-ins whose water may be off.
final class MaintenanceMarksTests: XCTestCase {
    private func store() async throws -> (WhoopStore, String) {
        let path = NSTemporaryDirectory() + "whoopstore-marks-\(UUID().uuidString).sqlite"
        return (try await WhoopStore(path: path), path)
    }

    func testDayMarksSetChangeAndClear() async throws {
        let (store, path) = try await store()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await store.setFoodDayComplete(deviceId: "d", day: "2026-12-01", complete: true)
        try await store.setFoodDayComplete(deviceId: "d", day: "2026-12-02", complete: false)
        try await store.setFoodDayComplete(deviceId: "other", day: "2026-12-01", complete: false)
        var marks = try await store.foodDayMarks(deviceId: "d", from: "2026-11-30", to: "2026-12-03")
        XCTAssertEqual(marks, ["2026-12-01": true, "2026-12-02": false])
        try await store.setFoodDayComplete(deviceId: "d", day: "2026-12-01", complete: false)
        try await store.setFoodDayComplete(deviceId: "d", day: "2026-12-02", complete: nil)
        marks = try await store.foodDayMarks(deviceId: "d", from: "2026-11-30", to: "2026-12-03")
        XCTAssertEqual(marks, ["2026-12-01": false])
    }

    func testWaterNoteRoundTripsAndUnknownReasonsAreSkipped() async throws {
        let (store, path) = try await store()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let row = BodyMeasurementRow(id: "w1", deviceId: "d", ts: 1_000, kind: .weight, value: 80.2,
                                     waterNote: "creatine,salty,future-reason")
        try await store.upsertBodyMeasurements([row, BodyMeasurementRow(id: "w2", deviceId: "d", ts: 2_000, kind: .weight, value: 80)])
        let back = try await store.bodyMeasurements(deviceId: "d")
        XCTAssertEqual(back.first { $0.id == "w1" }?.waterReasons, [.creatine, .salty])
        XCTAssertEqual(back.first { $0.id == "w2" }?.waterReasons, [])
        var cleared = row
        cleared.waterNote = nil
        try await store.upsertBodyMeasurements([cleared])
        let after = try await store.bodyMeasurements(deviceId: "d")
        XCTAssertNil(after.first { $0.id == "w1" }?.waterNote)
    }

    // MARK: v60: the marks follow the food log

    private func device(_ id: String, status: String) -> String {
        "INSERT INTO pairedDevice (id, brand, model, sourceKind, capabilities, status, addedAt, lastSeenAt) "
            + "VALUES ('\(id)', 'WHOOP', '5.0', 'strap', '[]', '\(status)', 0, 0);"
    }

    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    /// A store at v59 whose marks sit under two straps' ids moves them under the food log's id. Where both
    /// straps marked a day, the active strap's mark wins. Erasing a strap afterwards keeps every mark.
    func testV60MovesStrapMarksUnderTheFoodLogAndTheyOutliveAStrapErase() async throws {
        let path = NSTemporaryDirectory() + "whoopstore-marks-v60-\(UUID().uuidString).sqlite"
        defer { remove(path) }
        do {
            let queue = try DatabaseQueue(path: path)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v59-maintenance-marks")
            let seed = device("old-strap", status: "paired") + device("my-strap", status: "active") + """
                INSERT INTO foodDayMark (deviceId, day, complete) VALUES ('old-strap', '2026-12-01', 0);
                INSERT INTO foodDayMark (deviceId, day, complete) VALUES ('my-strap', '2026-12-01', 1);
                INSERT INTO foodDayMark (deviceId, day, complete) VALUES ('old-strap', '2026-12-02', 1);
                """
            try await queue.write { db in try db.execute(sql: seed) }
            try queue.close()
        }
        let store = try await WhoopStore(path: path)
        var marks = try await store.foodDayMarks(deviceId: ForkData.logDevice, from: "2026-11-30", to: "2026-12-03")
        XCTAssertEqual(marks, ["2026-12-01": true, "2026-12-02": true])
        for strap in ["old-strap", "my-strap"] {
            let left = try await store.foodDayMarks(deviceId: strap, from: "2026-11-30", to: "2026-12-03")
            XCTAssertEqual(left, [:], "no mark stays under \(strap)")
        }
        try await store.deleteAllData(deviceId: "my-strap")
        marks = try await store.foodDayMarks(deviceId: ForkData.logDevice, from: "2026-11-30", to: "2026-12-03")
        XCTAssertEqual(marks, ["2026-12-01": true, "2026-12-02": true])
    }

    /// A backup written before v60 holds its marks under a strap's id. Merged in, they land under the food
    /// log's id, and a mark the store already has stays as it was.
    func testMergedPreV60BackupMarksLandUnderTheFoodLog() async throws {
        let storePath = NSTemporaryDirectory() + "whoopstore-marks-store-\(UUID().uuidString).sqlite"
        let backupPath = NSTemporaryDirectory() + "whoopstore-marks-bak-\(UUID().uuidString).sqlite"
        defer { remove(storePath); remove(backupPath) }
        do {
            let bak = try DatabaseQueue(path: backupPath)
            try WhoopStore.makeMigrator().migrate(bak, upTo: "v59-maintenance-marks")
            try await bak.write { db in
                try db.execute(sql: """
                    INSERT INTO foodDayMark (deviceId, day, complete) VALUES ('their-strap', '2026-12-01', 0);
                    INSERT INTO foodDayMark (deviceId, day, complete) VALUES ('their-strap', '2026-12-02', 1);
                    """)
            }
            try bak.close()
        }
        do {
            let store = try await WhoopStore(path: storePath)
            try await store.setFoodDayComplete(deviceId: ForkData.logDevice, day: "2026-12-01", complete: true)
        }
        _ = try BackupMerge.merge(into: storePath, from: backupPath)
        let store = try await WhoopStore(path: storePath)
        let marks = try await store.foodDayMarks(deviceId: ForkData.logDevice, from: "2026-11-30", to: "2026-12-03")
        XCTAssertEqual(marks, ["2026-12-01": true, "2026-12-02": true])
        let left = try await store.foodDayMarks(deviceId: "their-strap", from: "2026-11-30", to: "2026-12-03")
        XCTAssertEqual(left, [:])
    }
}
