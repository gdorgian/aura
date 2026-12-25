import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// `dayInputFingerprints` returns a window's kept fingerprints while its input revisions, registry brand/model
/// and R-R source policy hold. A write that changes a fingerprint without stamping a revision would make it
/// serve a stale night, so every write path the store offers runs here with the memory warm, and after each
/// one the read must equal a fresh `hrFingerprint` + `dayStreamFingerprint` on every window.
final class DayInputFingerprintsTests: XCTestCase {

    /// A UTC midnight, so the windows can sit before, after and across one.
    private let mid = (1_790_000_000 / 86_400 + 1) * 86_400
    private var paths: [String] = []

    override func tearDown() {
        for path in paths {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
        }
        paths = []
    }

    /// One containing the writes, one before, one after, one across midnight, and one far ahead.
    private var windows: [(Int, Int)] {
        [(mid - 30 * 3600, mid + 24 * 3600), (mid - 5 * 86_400, mid - 3 * 86_400),
         (mid + 3 * 86_400, mid + 5 * 86_400), (mid - 3600, mid + 3600), (mid + 19 * 86_400, mid + 21 * 86_400)]
    }

    private func fresh(_ store: WhoopStore, _ deviceId: String, _ window: (Int, Int)) async throws -> String {
        let hr = try await store.hrFingerprint(deviceId: deviceId, from: window.0, to: window.1)
        let streams = try await store.dayStreamFingerprint(deviceId: deviceId, from: window.0, to: window.1)
        return "\(hr.count):\(hr.maxTs)|\(streams)"
    }

    /// A file the store under test lives in. When set, `check` also opens a second handle on it, whose memory
    /// is empty as after a relaunch, so its reads come from the saved entries.
    private var relaunchPath: String?

    /// The kept read first, then the fresh one, on every device and window. Also leaves the memory warm.
    private func check(_ store: WhoopStore, _ devices: [String], _ step: String) async throws {
        let relaunched: WhoopStore? = if let relaunchPath { try await WhoopStore(path: relaunchPath) } else { nil }
        for deviceId in devices {
            for window in windows {
                let now = try await fresh(store, deviceId, window)
                if let relaunched {
                    let saved = try await relaunched.dayInputFingerprints(deviceId: deviceId, from: window.0, to: window.1)
                    XCTAssertEqual("\(saved.hr.count):\(saved.hr.maxTs)|\(saved.streams)", now,
                                   "relaunched, \(step): \(deviceId) [\(window.0 - mid), \(window.1 - mid)]")
                }
                let kept = try await store.dayInputFingerprints(deviceId: deviceId, from: window.0, to: window.1)
                XCTAssertEqual("\(kept.hr.count):\(kept.hr.maxTs)|\(kept.streams)", now,
                               "\(step): \(deviceId) [\(window.0 - mid), \(window.1 - mid)]")
            }
        }
    }

    private func tempPath() -> String {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("noop-dayinput-\(UUID().uuidString).sqlite").path
        paths.append(path)
        return path
    }

    private func device(_ id: String, model: String, status: DeviceStatus) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: model, sourceKind: .liveBLE, capabilities: [.hr, .hrv],
                     status: status, addedAt: 1, lastSeenAt: 1)
    }

    func testTheKeptReadEqualsAFreshReadAfterEveryWritePath() async throws {
        try await everyWritePath(try await WhoopStore.inMemory())
    }

    /// The same writes on a file, with a second handle opened after each one: an entry saved by an earlier
    /// launch is never served once a write moved its window.
    func testTheSavedReadAfterARelaunchEqualsAFreshReadAfterEveryWritePath() async throws {
        let path = tempPath()
        relaunchPath = path
        defer { relaunchPath = nil }
        try await everyWritePath(try await WhoopStore(path: path))
    }

    private func everyWritePath(_ store: WhoopStore) async throws {
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        // `my-whoop` with the legacy bare model follows the active strap's R-R policy.
        try registry.add(device("my-whoop", model: "WHOOP", status: .paired))
        try registry.add(device("alias-five", model: "WHOOP", status: .active))
        try registry.add(device("strap-a", model: "5.0 MG", status: .paired))
        try registry.add(device("strap-b", model: "5.0 MG", status: .paired))
        let devices = ["my-whoop", "alias-five", "strap-a", "strap-b", "import-src"]
        let t = mid - 600
        let inside = windows[0]

        _ = try await store.insert(Streams(hr: [HRSample(ts: t - 60, bpm: 60), HRSample(ts: mid + 600, bpm: 61)],
                                           rr: [RRInterval(ts: t - 60, rrMs: 1000)]), deviceId: "my-whoop")
        try await check(store, devices, "seed")

        // Only the owner's R-R policy moves: a tagged beat on the active strap, on another day.
        var before = try await fresh(store, "my-whoop", inside)
        _ = try await store.insert(Streams(rr: [RRInterval(ts: mid + 10 * 86_400, rrMs: 900,
                                                           srcChannel: .whoop5Historical)]), deviceId: "alias-five")
        var after = try await fresh(store, "my-whoop", inside)
        XCTAssertNotEqual(before, after, "the policy flip must move the fingerprint")
        try await check(store, devices, "active strap tagged")

        let each: [(String, Streams)] = [
            ("hr", Streams(hr: [HRSample(ts: t, bpm: 62)])),
            ("ppgHr", Streams(ppgHr: [PpgHrSample(ts: t + 1, bpm: 63, conf: 0.9)])),
            ("rr", Streams(rr: [RRInterval(ts: t, rrMs: 950)])),
            ("sleepState", Streams(sleepState: [SleepStateSample(ts: t, state: 2)])),
            ("resp", Streams(resp: [RespSample(ts: t, raw: 10)])),
            ("spo2", Streams(spo2: [SpO2Sample(ts: t, red: 1, ir: 2)])),
            ("gravity", Streams(gravity: [GravitySample(ts: t, x: 0, y: 0, z: 1)])),
            ("steps", Streams(steps: [StepSample(ts: t, counter: 5)])),
            ("skinTemp", Streams(skinTemp: [SkinTempSample(ts: t, raw: 300)])),
            ("events", Streams(events: [WhoopEvent(ts: t, kind: "WRIST_ON", payload: [:])])),
        ]
        for (name, streams) in each {
            _ = try await store.insert(streams, deviceId: "my-whoop")
            try await check(store, devices, "insert \(name)")
            let hitsBefore = await store.dayInputHits
            _ = try await store.insert(streams, deviceId: "my-whoop")
            try await check(store, devices, "duplicate \(name)")
            // Every window is a hit after a duplicate, so the comparisons above test the kept values.
            let hitsAfter = await store.dayInputHits
            XCTAssertEqual(hitsAfter - hitsBefore, devices.count * windows.count, "duplicate \(name)")
        }

        // A standard-BLE beat promoted to history by its second observation.
        _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 100, rrMs: 800, srcChannel: .whoop5Standard)]),
                                   deviceId: "my-whoop")
        try await check(store, devices, "standard beat")
        before = try await fresh(store, "my-whoop", inside)
        _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 100, rrMs: 800, srcChannel: .whoop5Historical)]),
                                   deviceId: "my-whoop")
        after = try await fresh(store, "my-whoop", inside)
        XCTAssertNotEqual(before, after, "the promotion must move the fingerprint")
        try await check(store, devices, "promotion to history")

        // An unlabelled beat promoted to WHOOP 4 history.
        _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 200, rrMs: 810)]), deviceId: "my-whoop")
        try await check(store, devices, "unlabelled beat")
        before = try await fresh(store, "my-whoop", inside)
        _ = try await store.insert(Streams(rr: [RRInterval(ts: t + 200, rrMs: 810, srcChannel: .whoop4Historical)]),
                                   deviceId: "my-whoop")
        after = try await fresh(store, "my-whoop", inside)
        XCTAssertNotEqual(before, after, "the WHOOP 4 promotion must move the fingerprint")
        try await check(store, devices, "promotion to WHOOP 4 history")

        // A fill beat banked before its second's heart rate, then marked by a duplicate batch that inserts nothing.
        let fill = Streams(rr: [RRInterval(ts: t + 300, rrMs: 500, srcChannel: .whoop5Historical)])
        _ = try await store.insert(fill, deviceId: "my-whoop")
        try await check(store, devices, "fill beat without heart rate")
        _ = try await store.insert(Streams(hr: [HRSample(ts: t + 300, bpm: 70)]), deviceId: "my-whoop")
        try await check(store, devices, "heart rate for the fill beat")
        before = try await fresh(store, "my-whoop", inside)
        let again = try await store.insert(fill, deviceId: "my-whoop")
        XCTAssertEqual(again.rr, 0)
        after = try await fresh(store, "my-whoop", inside)
        XCTAssertNotEqual(before, after, "the mark must move the fingerprint")
        try await check(store, devices, "fill mark")

        // Heart rate removed across midnight.
        before = try await fresh(store, "my-whoop", windows[3])
        let deleted = try await store.deleteHrSamples(deviceId: "my-whoop", from: mid - 3600, to: mid + 3600)
        XCTAssertGreaterThan(deleted, 0)
        after = try await fresh(store, "my-whoop", windows[3])
        XCTAssertNotEqual(before, after)
        try await check(store, devices, "deleteHrSamples")

        try await store.recordEvent(deviceId: "my-whoop", ts: t + 400, kind: "APP_VERSION_CHANGED", payloadJSON: "{}")
        try await check(store, devices, "recordEvent")

        try registry.setModel("my-whoop", model: "5.0 MG")
        try await check(store, devices, "registry model")

        // Rows a bad clock dated ahead, then healed away.
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid + 20 * 86_400, bpm: 70)],
                                           gravity: [GravitySample(ts: mid + 20 * 86_400, x: 0, y: 1, z: 0)]),
                                   deviceId: "my-whoop")
        try await check(store, devices, "future rows")
        let healed = try await store.healImplausibleTimestamps(now: mid + 2 * 86_400, todayLocalDayKey: "2099-01-01")
        XCTAssertGreaterThan(healed.rawRowsDeleted, 0)
        try await check(store, devices, "heal")

        _ = try await store.insert(Streams(hr: [HRSample(ts: t, bpm: 66)], rr: [RRInterval(ts: t, rrMs: 990)]),
                                   deviceId: "alias-five")
        try await check(store, devices, "alias data")
        try await store.deleteAllData(deviceId: "alias-five")
        try await check(store, devices, "deleteAllData")

        // A provisional id's rows moved onto the id it is adopted into.
        _ = try await store.insert(Streams(hr: [HRSample(ts: t, bpm: 71), HRSample(ts: t + 5, bpm: 72)]),
                                   deviceId: "strap-a")
        _ = try await store.insert(Streams(hr: [HRSample(ts: t, bpm: 80)], resp: [RespSample(ts: t, raw: 4)]),
                                   deviceId: "strap-b")
        try await check(store, devices, "two straps")
        XCTAssertTrue(try registry.adoptSerialIdentity(from: "strap-a", to: "strap-b"))
        try await check(store, devices, "adoptSerialIdentity")

        // An import, then its undo.
        let marks = try await store.importWatermarks()
        _ = try await store.insert(Streams(hr: [HRSample(ts: t, bpm: 75)], spo2: [SpO2Sample(ts: t, red: 3, ir: 4)]),
                                   deviceId: "import-src")
        let batch = try await store.recordImport(kind: .file, source: "Test", fileName: nil, before: marks,
                                                 deviceIds: ["import-src"])
        try await check(store, devices, "import")
        let removed = try await store.undoImport(batch.id)
        XCTAssertGreaterThan(removed, 0)
        try await check(store, devices, "undo import")
    }

    func testABackupMergeIntoTheOpenStoreIsSeen() async throws {
        let dir = FileManager.default.temporaryDirectory
        let path = dir.appendingPathComponent("noop-dayinput-\(UUID().uuidString).sqlite").path
        let backupPath = dir.appendingPathComponent("noop-dayinput-\(UUID().uuidString).sqlite").path
        paths += [path, backupPath]
        _ = try await WhoopStore(path: backupPath)
        let mid = mid
        try await DatabaseQueue(path: backupPath).write { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', ?, 50)",
                           arguments: [mid - 900])
            try db.execute(sql: "INSERT INTO respSample (deviceId, ts, raw) VALUES ('my-whoop', ?, 9)",
                           arguments: [mid + 900])
        }

        let store = try await WhoopStore(path: path)
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 600, bpm: 60)]), deviceId: "my-whoop")
        try await check(store, ["my-whoop"], "before merge")
        let before = try await fresh(store, "my-whoop", windows[3])
        let summary = try BackupMerge.merge(into: path, from: backupPath)
        XCTAssertGreaterThan(summary.rowsAdded, 0)
        let after = try await fresh(store, "my-whoop", windows[3])
        XCTAssertNotEqual(before, after)
        try await check(store, ["my-whoop"], "after merge")
    }

    func testARepeatedReadIsAHitUntilAWriteLandsInItsWindow() async throws {
        let store = try await WhoopStore.inMemory()
        try DeviceRegistryStore(dbQueue: store.registryWriter)
            .add(device("my-whoop", model: "5.0 MG", status: .active))
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 600, bpm: 60)]), deviceId: "my-whoop")
        let (from, to) = windows[0]

        let first = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        _ = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        var hits = await store.dayInputHits, misses = await store.dayInputMisses
        XCTAssertEqual([hits, misses], [1, 1], "the second read is a hit")

        // Outside the window's UTC days, and inside it under another device: still a hit.
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid + 4 * 86_400, bpm: 61)]), deviceId: "my-whoop")
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 300, bpm: 62)]), deviceId: "other")
        let unchanged = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        hits = await store.dayInputHits; misses = await store.dayInputMisses
        XCTAssertEqual([hits, misses], [2, 1], "a write outside the window keeps the hit")
        XCTAssertEqual(unchanged.streams, first.streams)

        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 300, bpm: 63)]), deviceId: "my-whoop")
        let changed = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        hits = await store.dayInputHits; misses = await store.dayInputMisses
        XCTAssertEqual([hits, misses], [2, 2], "a write inside the window misses")
        XCTAssertEqual(changed.hr.count, first.hr.count + 1)

        // A later end for the same start is a different window.
        _ = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to + 60)
        misses = await store.dayInputMisses
        XCTAssertEqual(misses, 3)
    }

    func testARelaunchReadsTheSavedEntriesInsteadOfComputing() async throws {
        let path = tempPath()
        let first = try await WhoopStore(path: path)
        try DeviceRegistryStore(dbQueue: first.registryWriter).add(device("my-whoop", model: "5.0 MG", status: .active))
        _ = try await first.insert(Streams(hr: [HRSample(ts: mid - 600, bpm: 60)],
                                           rr: [RRInterval(ts: mid - 600, rrMs: 900, srcChannel: .whoop5Historical)]),
                                   deviceId: "my-whoop")
        for window in windows { _ = try await first.dayInputFingerprints(deviceId: "my-whoop", from: window.0, to: window.1) }

        let second = try await WhoopStore(path: path)
        for window in windows {
            let saved = try await second.dayInputFingerprints(deviceId: "my-whoop", from: window.0, to: window.1)
            let now = try await fresh(second, "my-whoop", window)
            XCTAssertEqual("\(saved.hr.count):\(saved.hr.maxTs)|\(saved.streams)", now)
        }
        let savedHits = await second.dayInputSavedHits, misses = await second.dayInputMisses
        XCTAssertEqual([savedHits, misses], [windows.count, 0], "every window comes from the saved entries")

        // A write while the second handle was not looking: its window computes again.
        _ = try await first.insert(Streams(rr: [RRInterval(ts: mid - 500, rrMs: 910, srcChannel: .whoop5Historical)]),
                                   deviceId: "my-whoop")
        let third = try await WhoopStore(path: path)
        _ = try await third.dayInputFingerprints(deviceId: "my-whoop", from: windows[0].0, to: windows[0].1)
        let thirdMisses = await third.dayInputMisses
        XCTAssertEqual(thirdMisses, 1)
    }

    func testAnEntryFromAnotherBuildIsNotUsed() async throws {
        let path = tempPath()
        let store = try await WhoopStore(path: path)
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 600, bpm: 60)]), deviceId: "my-whoop")
        let (from, to) = windows[0]
        _ = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        try await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE dayInputMemo SET codeStamp = 'older build', hrCount = 99")
        }
        let relaunched = try await WhoopStore(path: path)
        let read = try await relaunched.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        XCTAssertEqual(read.hr.count, 1)
        let misses = await relaunched.dayInputMisses
        XCTAssertEqual(misses, 1)
    }

    func testAMergeNeverBringsTheBackupsSavedEntries() async throws {
        // The backup saved an entry for the same window over other rows. The merge must not copy it, and the
        // merged store must compute the window again.
        let backupPath = tempPath(), path = tempPath()
        let backup = try await WhoopStore(path: backupPath)
        _ = try await backup.insert(Streams(hr: [HRSample(ts: mid - 900, bpm: 50)]), deviceId: "my-whoop")
        let (from, to) = windows[0]
        _ = try await backup.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)

        let store = try await WhoopStore(path: path)
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 600, bpm: 60)]), deviceId: "my-whoop")
        _ = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        _ = try BackupMerge.merge(into: path, from: backupPath)

        let relaunched = try await WhoopStore(path: path)
        let read = try await relaunched.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        let now = try await fresh(relaunched, "my-whoop", windows[0])
        XCTAssertEqual("\(read.hr.count):\(read.hr.maxTs)|\(read.streams)", now)
        XCTAssertEqual(read.hr.count, 2)
    }

    func testARestoredCopyServesOnlyItsOwnEntries() async throws {
        // A copy of the file taken earlier, then the original moves on: the copy reads its own rows' entries.
        let path = tempPath(), copyPath = tempPath()
        let store = try await WhoopStore(path: path)
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 600, bpm: 60)]), deviceId: "my-whoop")
        let (from, to) = windows[0]
        _ = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        try await store.registryWriter.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [copyPath])
        }
        _ = try await store.insert(Streams(hr: [HRSample(ts: mid - 500, bpm: 61)]), deviceId: "my-whoop")
        _ = try await store.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)

        let restored = try await WhoopStore(path: copyPath)
        let read = try await restored.dayInputFingerprints(deviceId: "my-whoop", from: from, to: to)
        let now = try await fresh(restored, "my-whoop", windows[0])
        XCTAssertEqual("\(read.hr.count):\(read.hr.maxTs)|\(read.streams)", now)
        XCTAssertEqual(read.hr.count, 1)
    }
}
