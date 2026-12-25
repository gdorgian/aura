import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// `analysisFingerprint` `v7` replaced four `COUNT(*)` over `rrInterval` (the WHOOP 5 history and standard
/// counts, the tagged count and the WHOOP 4 history count) with the sensor-write sequence. That is only safe
/// while every write that changes one of those counts also bumps the sequence. Each write path the store
/// offers runs here; after each one, "the `v6` text changed" must imply "the `v7` text changed".
final class AnalysisFingerprintSequenceTests: XCTestCase {

    private let mid = (1_790_000_000 / 86_400 + 1) * 86_400
    private var paths: [String] = []

    override func tearDown() {
        for path in paths {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        paths = []
    }

    /// The `v6` text, read the way the store read it before `v7`.
    private func legacy(_ store: WhoopStore) async throws -> String {
        try await store.registryWriter.read { db in
            let row = try Row.fetchOne(db, sql: """
                SELECT
                  (SELECT COALESCE(MAX(rowid), 0) FROM hrSample) AS h,
                  (SELECT COALESCE(MAX(rowid), 0) FROM ppgHrSample) AS p,
                  (SELECT COALESCE(MAX(rowid), 0) FROM rrInterval) AS r,
                  (SELECT COUNT(*) FROM rrInterval WHERE srcChannel = 5
                     AND (tsSuspect IS NULL OR tsSuspect <> 1)) AS w5,
                  (SELECT COUNT(*) FROM rrInterval WHERE srcChannel = 7
                     AND (tsSuspect IS NULL OR tsSuspect <> 1)) AS w7,
                  (SELECT COUNT(*) FROM rrInterval WHERE srcChannel IN (5, 6, 7)) AS w5tagged,
                  (SELECT COUNT(*) FROM rrInterval WHERE srcChannel = 8) AS w4history,
                  (SELECT COALESCE(GROUP_CONCAT(identity, ';'), '') FROM
                    (SELECT QUOTE(id) || ':' || QUOTE(brand) || ':' || QUOTE(model) || ':' || QUOTE(status) AS identity
                     FROM pairedDevice ORDER BY id)) AS registry,
                  (SELECT COALESCE(MAX(rowid), 0) FROM respSample) AS x,
                  (SELECT COALESCE(MAX(rowid), 0) FROM gravitySample) AS g,
                  (SELECT COALESCE(MAX(rowid), 0) FROM sleepStateSample) AS s,
                  (SELECT COALESCE(MAX(rowid), 0) FROM event) AS e,
                  (SELECT COALESCE(MAX(rowid), 0) FROM spo2Sample) AS o,
                  (SELECT COALESCE(MAX(rowid), 0) FROM skinTempSample) AS t,
                  (SELECT COALESCE(MAX(rowid), 0) FROM stepSample) AS z
                """)!
            let tails = ["h", "p", "r", "x", "g", "s", "e", "o", "t", "z"].map { $0 + String(row[$0] as Int) }
            return "v6|" + tails.joined(separator: "|")
                + "|w5\(row["w5"] as Int)|w7\(row["w7"] as Int)|tagged\(row["w5tagged"] as Int)"
                + "|w4history\(row["w4history"] as Int)|registry\(row["registry"] as String)"
        }
    }

    /// The four counts alone, so a step can also assert that it really moved one of them.
    private func counts(_ store: WhoopStore) async throws -> [Int] {
        try await store.registryWriter.read { db in
            try [
                "SELECT COUNT(*) FROM rrInterval WHERE srcChannel = 5 AND (tsSuspect IS NULL OR tsSuspect <> 1)",
                "SELECT COUNT(*) FROM rrInterval WHERE srcChannel = 7 AND (tsSuspect IS NULL OR tsSuspect <> 1)",
                "SELECT COUNT(*) FROM rrInterval WHERE srcChannel IN (5, 6, 7)",
                "SELECT COUNT(*) FROM rrInterval WHERE srcChannel = 8",
            ].map { try Int.fetchOne(db, sql: $0) ?? 0 }
        }
    }

    private struct Snapshot {
        let legacy: String
        let current: String
        let counts: [Int]
        let frontier: Int
    }

    private func snapshot(_ store: WhoopStore) async throws -> Snapshot {
        let frontier = try await store.registryWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(rowid), 0) FROM rrInterval") ?? 0
        }
        return Snapshot(legacy: try await legacy(store), current: try await store.analysisFingerprint(),
                        counts: try await counts(store), frontier: frontier)
    }

    /// Runs one write and checks the implication. `movesCounts`: the step must change one of the four counts
    /// with the R-R frontier left where it was, so it is a case only the counts used to see.
    private func step(_ store: WhoopStore, _ name: String, movesCounts: Bool = false,
                      _ write: () async throws -> Void) async throws {
        let before = try await snapshot(store)
        try await write()
        let after = try await snapshot(store)
        XCTAssertTrue(after.current.hasPrefix("v7|"), name)
        if before.legacy != after.legacy {
            XCTAssertNotEqual(before.current, after.current, "\(name): the v6 text moved and the v7 text did not")
        }
        if before.counts != after.counts {
            XCTAssertNotEqual(before.current, after.current, "\(name): an R-R count moved and the v7 text did not")
        }
        if movesCounts {
            XCTAssertNotEqual(before.counts, after.counts, "\(name): the step must move a count")
            XCTAssertEqual(before.frontier, after.frontier, "\(name): the step must leave the R-R frontier")
        }
    }

    private func device(_ id: String, model: String, status: DeviceStatus) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: model, sourceKind: .liveBLE, capabilities: [.hr, .hrv],
                     status: status, addedAt: 1, lastSeenAt: 1)
    }

    func testEveryWriteThatMovesAnRRCountMovesTheFingerprint() async throws {
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.add(device("my-whoop", model: "5.0 MG", status: .active))
        try registry.add(device("strap-a", model: "5.0 MG", status: .paired))
        try registry.add(device("strap-b", model: "5.0 MG", status: .paired))
        let t = mid - 600

        try await step(store, "seed") {
            _ = try await store.insert(Streams(hr: [HRSample(ts: t - 60, bpm: 60)],
                                               rr: [RRInterval(ts: t - 60, rrMs: 1000)]), deviceId: "my-whoop")
        }
        for (name, source) in [("standard", RRSourceChannel.whoop5Standard), ("history", .whoop5Historical),
                               ("WHOOP 4 history", .whoop4Historical)] {
            try await step(store, "insert \(name)") {
                _ = try await store.insert(Streams(rr: [RRInterval(ts: t + source.rawValue, rrMs: 900,
                                                                   srcChannel: source)]), deviceId: "my-whoop")
            }
            try await step(store, "duplicate \(name)") {
                _ = try await store.insert(Streams(rr: [RRInterval(ts: t + source.rawValue, rrMs: 900,
                                                                   srcChannel: source)]), deviceId: "my-whoop")
            }
        }

        // An unlabelled beat, then its standard observation, then its history observation: two promotions.
        try await step(store, "unlabelled beat") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 100, rrMs: 800)]), deviceId: "my-whoop")
        }
        try await step(store, "promotion to standard", movesCounts: true) {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 100, rrMs: 800, srcChannel: .whoop5Standard)]),
                                       deviceId: "my-whoop")
        }
        try await step(store, "promotion to history", movesCounts: true) {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 100, rrMs: 800, srcChannel: .whoop5Historical)]),
                                       deviceId: "my-whoop")
        }
        try await step(store, "second unlabelled beat") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 200, rrMs: 810)]), deviceId: "my-whoop")
        }
        try await step(store, "promotion to WHOOP 4 history", movesCounts: true) {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 200, rrMs: 810, srcChannel: .whoop4Historical)]),
                                       deviceId: "my-whoop")
        }

        // A fill beat banked before its second's heart rate, then marked by a duplicate batch.
        let fill = Streams(rr: [RRInterval(ts: t + 300, rrMs: 500, srcChannel: .whoop5Historical)])
        try await step(store, "fill beat") { _ = try await store.insert(fill, deviceId: "my-whoop") }
        try await step(store, "heart rate for the fill beat") {
            _ = try await store.insert(Streams(hr: [HRSample(ts: t + 300, bpm: 70)]), deviceId: "my-whoop")
        }
        try await step(store, "fill mark", movesCounts: true) { _ = try await store.insert(fill, deviceId: "my-whoop") }

        // A future-dated history beat banked BEFORE a normal one, so the heal deletes a row below the frontier.
        try await step(store, "future beat") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: mid + 20 * 86_400, rrMs: 700,
                                                               srcChannel: .whoop5Historical)]), deviceId: "my-whoop")
        }
        try await step(store, "beat after the future one") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 400, rrMs: 720)]), deviceId: "my-whoop")
        }
        try await step(store, "heal", movesCounts: true) {
            let healed = try await store.healImplausibleTimestamps(now: mid + 2 * 86_400, todayLocalDayKey: "2099-01-01")
            XCTAssertGreaterThan(healed.rawRowsDeleted, 0)
        }

        // A device's tagged beats below the frontier, then all its data deleted.
        try await step(store, "strap-a beats") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 500, rrMs: 730, srcChannel: .whoop5Historical)]),
                                       deviceId: "strap-a")
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 501, rrMs: 731)]), deviceId: "my-whoop")
        }
        try await step(store, "deleteAllData", movesCounts: true) { try await store.deleteAllData(deviceId: "strap-a") }

        // A provisional id adopted into one that holds the same beat: the clash is dropped.
        try await step(store, "two straps") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 600, rrMs: 740, srcChannel: .whoop5Historical)]),
                                       deviceId: "strap-b")
            try registry.add(device("strap-c", model: "5.0 MG", status: .paired))
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 600, rrMs: 740, srcChannel: .whoop5Historical)]),
                                       deviceId: "strap-c")
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 601, rrMs: 741)]), deviceId: "my-whoop")
        }
        try await step(store, "adoptSerialIdentity", movesCounts: true) {
            XCTAssertTrue(try registry.adoptSerialIdentity(from: "strap-c", to: "strap-b"))
        }

        // An import of tagged beats, a later beat, then the import undone.
        let marks = try await store.importWatermarks()
        try await step(store, "import") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 700, rrMs: 750, srcChannel: .whoop5Historical)]),
                                       deviceId: "import-src")
        }
        let batch = try await store.recordImport(kind: .file, source: "Test", fileName: nil, before: marks,
                                                 deviceIds: ["import-src"])
        try await step(store, "beat after the import") {
            _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 701, rrMs: 751)]), deviceId: "my-whoop")
        }
        try await step(store, "undo import", movesCounts: true) {
            let removed = try await store.undoImport(batch.id)
            XCTAssertGreaterThan(removed, 0)
        }

        try await step(store, "registry model") { try registry.setModel("my-whoop", model: "4.0") }
    }

    func testABackupMergeOfTaggedBeatsMovesTheFingerprint() async throws {
        let dir = FileManager.default.temporaryDirectory
        let path = dir.appendingPathComponent("noop-fpseq-\(UUID().uuidString).sqlite").path
        let backupPath = dir.appendingPathComponent("noop-fpseq-\(UUID().uuidString).sqlite").path
        paths += [path, backupPath]
        _ = try await WhoopStore(path: backupPath)
        let mid = mid
        try await DatabaseQueue(path: backupPath).write { db in
            try db.execute(sql: """
                INSERT INTO rrInterval (deviceId, ts, rrMs, seq, ord, srcChannel) VALUES ('my-whoop', ?, 900, 0, 0, 5)
                """, arguments: [mid - 900])
        }
        let store = try await WhoopStore(path: path)
        _ = try await store.insert(Streams(rr: [RRInterval(ts: mid - 600, rrMs: 1000)]), deviceId: "my-whoop")
        try await step(store, "backup merge") {
            let summary = try BackupMerge.merge(into: path, from: backupPath)
            XCTAssertGreaterThan(summary.rowsAdded, 0)
        }
    }
}
