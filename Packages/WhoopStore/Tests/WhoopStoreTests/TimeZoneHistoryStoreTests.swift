import XCTest
import GRDB
@testable import WhoopStore

/// v61: the phone's time zone history.
final class TimeZoneHistoryStoreTests: XCTestCase {
    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    private func path(_ name: String) -> String {
        NSTemporaryDirectory() + "whoopstore-tz-\(name)-\(UUID().uuidString).sqlite"
    }

    /// The first write seeds `since = 0`; the same zone again writes nothing; a new zone appends at its time.
    func testSeedsThenAppendsOnlyOnAChange() async throws {
        let p = path("record"); defer { remove(p) }
        let store = try await WhoopStore(path: p)
        var r = try await store.recordTimeZone(identifier: "Europe/Athens", offsetSeconds: 7200, at: Date(timeIntervalSince1970: 1_000_000))
        XCTAssertEqual(r.history, [TimeZoneRow(since: 0, identifier: "Europe/Athens", offsetSeconds: 7200)])
        XCTAssertTrue(r.appended)
        // Daylight saving moves the offset, not the zone: no row.
        r = try await store.recordTimeZone(identifier: "Europe/Athens", offsetSeconds: 10800, at: Date(timeIntervalSince1970: 2_000_000))
        XCTAssertFalse(r.appended)
        XCTAssertEqual(r.history.count, 1)
        r = try await store.recordTimeZone(identifier: "Asia/Tokyo", offsetSeconds: 32400, at: Date(timeIntervalSince1970: 3_000_000))
        XCTAssertTrue(r.appended)
        XCTAssertEqual(r.history.last, TimeZoneRow(since: 3_000_000, identifier: "Asia/Tokyo", offsetSeconds: 32400))
        // A clock set back never writes a row before the newest one.
        r = try await store.recordTimeZone(identifier: "Europe/Athens", offsetSeconds: 7200, at: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(r.history.map(\.since), [0, 3_000_000, 3_000_001])
        let read = try await store.timeZoneHistory()
        XCTAssertEqual(read, r.history)
    }

    /// A store from before v61 gains the empty table and keeps its other rows.
    func testMigratesAStoreFromV60() async throws {
        let p = path("v60"); defer { remove(p) }
        do {
            let queue = try DatabaseQueue(path: p)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v60-food-day-marks-follow-food-log")
            let has = try await queue.read { db in try db.tableExists("timeZoneHistory") }
            XCTAssertFalse(has)
            try queue.close()
        }
        let store = try await WhoopStore(path: p)
        let rows = try await store.timeZoneHistory()
        XCTAssertEqual(rows, [])
    }

    /// A backup written before v61 has no history: it merges as before and the store's history stays.
    func testMergingABackupWithoutTheTableKeepsTheStoreHistory() async throws {
        let storePath = path("store"), backupPath = path("bak")
        defer { remove(storePath); remove(backupPath) }
        do {
            let bak = try DatabaseQueue(path: backupPath)
            try WhoopStore.makeMigrator().migrate(bak, upTo: "v60-food-day-marks-follow-food-log")
            try bak.close()
        }
        do {
            let store = try await WhoopStore(path: storePath)
            _ = try await store.recordTimeZone(identifier: "Europe/Athens", offsetSeconds: 7200, at: Date())
        }
        _ = try BackupMerge.merge(into: storePath, from: backupPath)
        let store = try await WhoopStore(path: storePath)
        let rows = try await store.timeZoneHistory()
        XCTAssertEqual(rows, [TimeZoneRow(since: 0, identifier: "Europe/Athens", offsetSeconds: 7200)])
    }

    /// A backup with a history brings its rows; a row the store already has at the same moment is kept.
    func testMergingABackupWithAHistoryAddsItsRows() async throws {
        let storePath = path("store2"), backupPath = path("bak2")
        defer { remove(storePath); remove(backupPath) }
        do {
            let bak = try await WhoopStore(path: backupPath)
            _ = try await bak.recordTimeZone(identifier: "Europe/London", offsetSeconds: 0, at: Date(timeIntervalSince1970: 10))
            _ = try await bak.recordTimeZone(identifier: "Asia/Tokyo", offsetSeconds: 32400, at: Date(timeIntervalSince1970: 5_000))
        }
        do {
            let store = try await WhoopStore(path: storePath)
            _ = try await store.recordTimeZone(identifier: "Europe/Athens", offsetSeconds: 7200, at: Date(timeIntervalSince1970: 10))
        }
        _ = try BackupMerge.merge(into: storePath, from: backupPath)
        let store = try await WhoopStore(path: storePath)
        let rows = try await store.timeZoneHistory()
        XCTAssertEqual(rows, [TimeZoneRow(since: 0, identifier: "Europe/Athens", offsetSeconds: 7200),
                              TimeZoneRow(since: 5_000, identifier: "Asia/Tokyo", offsetSeconds: 32400)])
    }
}
