import XCTest
import GRDB
@testable import WhoopStore

/// v69: what Aura found, kept for the page What changed.
final class FindingStoreTests: XCTestCase {
    private func remove(_ path: String) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
    }

    private func path(_ name: String) -> String {
        NSTemporaryDirectory() + "whoopstore-finding-\(name)-\(UUID().uuidString).sqlite"
    }

    private func row(_ id: String, at: Int, _ title: String = "Worth a look") -> FindingRow {
        FindingRow(id: id, deviceId: "noop-log", at: at, kind: "illness", title: title, message: "m")
    }

    func testNewestFirstAndOneRowForEachFinding() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertFindings([row("a", at: 100), row("b", at: 300), row("c", at: 200)])
        try await store.upsertFindings([row("a", at: 400, "Told again")])
        let read = try await store.findings(deviceId: "noop-log")
        XCTAssertEqual(read.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(read.first?.title, "Told again")
    }

    /// A store from before v69 gains the empty table and keeps what it had.
    func testMigratesAStoreFromV68() async throws {
        let p = path("v68"); defer { remove(p) }
        do {
            let queue = try DatabaseQueue(path: p)
            try WhoopStore.makeMigrator().migrate(queue, upTo: "v68-food-makeup")
            let has = try await queue.read { db in try db.tableExists("finding") }
            XCTAssertFalse(has)
            try await queue.write { db in
                try db.execute(sql: "INSERT INTO timeZoneHistory (since, identifier, offsetSeconds) VALUES (0, 'Europe/Athens', 7200)")
            }
            try queue.close()
        }
        let store = try await WhoopStore(path: p)
        let rows = try await store.findings(deviceId: "noop-log")
        XCTAssertEqual(rows, [])
        let zones = try await store.timeZoneHistory()
        XCTAssertEqual(zones.count, 1)
    }

    /// A merged backup adds its findings, and a finding on both sides keeps the store's words.
    func testMergingABackupAddsItsFindings() async throws {
        let storePath = path("store"), backupPath = path("bak")
        defer { remove(storePath); remove(backupPath) }
        do {
            let bak = try await WhoopStore(path: backupPath)
            try await bak.upsertFindings([row("a", at: 100, "backup"), row("b", at: 200, "backup")])
        }
        do {
            let store = try await WhoopStore(path: storePath)
            try await store.upsertFindings([row("a", at: 100, "store")])
        }
        _ = try BackupMerge.merge(into: storePath, from: backupPath)
        let store = try await WhoopStore(path: storePath)
        let titles = try await store.findings(deviceId: "noop-log").map(\.title)
        XCTAssertEqual(titles, ["backup", "store"])
    }

    /// Delete my account deletes by source, so the table is on that list.
    func testDeletedWithItsSource() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertFindings([row("a", at: 100)])
        try await store.deleteAllData(deviceId: "noop-log")
        let rows = try await store.findings(deviceId: "noop-log")
        XCTAssertEqual(rows, [])
    }
}
