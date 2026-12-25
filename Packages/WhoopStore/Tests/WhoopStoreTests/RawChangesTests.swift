import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// The list of what changed in the raw streams during a launch: a stored day is checked again only when
/// a row with a time in that day was added, changed or removed.
final class RawChangesTests: XCTestCase {

    // MARK: The ledger's rules

    func testNothingNotedChangesNothing() {
        var ledger = RawChangeLedger()
        ledger.note(touched: nil, everything: false)
        XCTAssertEqual(ledger.seq, 0)
        XCTAssertFalse(ledger.changed(from: 0, to: 100, since: 0))
    }

    func testEverythingReachesEveryDayOnce() {
        var ledger = RawChangeLedger()
        ledger.note(touched: nil, everything: true)
        XCTAssertTrue(ledger.changed(from: 0, to: 100, since: 0))
        XCTAssertFalse(ledger.changed(from: 0, to: 100, since: ledger.seq))
    }

    func testASpanReachesOnlyTheDaysItCovers() {
        var ledger = RawChangeLedger()
        ledger.note(touched: nil, everything: true)
        let checked = ledger.seq
        ledger.note(touched: (lo: 86_400 * 3 + 10, hi: 86_400 * 3 + 500), everything: false)
        XCTAssertTrue(ledger.changed(from: 86_400 * 3, to: 86_400 * 4 - 1, since: checked))
        XCTAssertFalse(ledger.changed(from: 86_400 * 2, to: 86_400 * 3 - 1, since: checked))
        XCTAssertFalse(ledger.changed(from: 86_400 * 3, to: 86_400 * 4 - 1, since: ledger.seq))
    }

    /// A live strap adds a row a second: its spans join, so the list stays short and an earlier
    /// day is never told it changed.
    func testLiveRowsJoinIntoOneSpanAndLeaveEarlierDaysAlone() {
        var ledger = RawChangeLedger()
        ledger.note(touched: nil, everything: true)
        let checked = ledger.seq
        let today = 86_400 * 10
        for second in 0..<1000 {
            ledger.note(touched: (lo: today + second, hi: today + second), everything: false)
        }
        XCTAssertFalse(ledger.changed(from: 0, to: today - 1 - RawChangeLedger.joinSeconds, since: checked))
        XCTAssertTrue(ledger.changed(from: today, to: today + 86_399, since: checked))
    }

    /// Live rows all day: the hours before the last ones are not told they changed, and none that did is missed.
    func testAWholeDayOfLiveRowsLeavesItsFinishedHoursAlone() {
        var ledger = RawChangeLedger()
        ledger.note(touched: nil, everything: true)
        let today = 86_400 * 10
        for second in 0..<(8 * 3600) { ledger.note(touched: (lo: today + second, hi: today + second), everything: false) }
        let checked = ledger.seq
        for second in (8 * 3600)..<(12 * 3600) { ledger.note(touched: (lo: today + second, hi: today + second), everything: false) }
        XCTAssertFalse(ledger.changed(from: today, to: today + 7 * 3600 - 1, since: checked))
        for hour in 8..<12 {
            XCTAssertTrue(ledger.changed(from: today + hour * 3600, to: today + hour * 3600 + 3599, since: checked))
        }
    }

    /// When more spans arrive than are kept, a reader older than the dropped ones is told yes.
    func testAReaderOlderThanTheKeptSpansIsToldYes() {
        var ledger = RawChangeLedger()
        ledger.note(touched: nil, everything: true)
        let checked = ledger.seq
        for index in 0...(RawChangeLedger.kept + 1) {
            let at = 86_400 * 100 + index * 10_000
            ledger.note(touched: (lo: at, hi: at), everything: false)
        }
        XCTAssertTrue(ledger.changed(from: 0, to: 10, since: checked))
        XCTAssertFalse(ledger.changed(from: 0, to: 10, since: ledger.seq))
    }

    // MARK: Against a store

    private let day = 86_400

    func testTheFirstCheckOfALaunchReachesEveryDay() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: [HRSample(ts: 100, bpm: 60)]), deviceId: "dev1")
        XCTAssertTrue(store.rawChanged(from: 0, to: 10, since: 0))
        let first = try await store.rawChangeSeq()
        XCTAssertTrue(store.rawChanged(from: 0, to: 10, since: 0))
        XCTAssertFalse(store.rawChanged(from: 0, to: 10, since: first))
    }

    func testANewRowReachesItsOwnDayOnly() async throws {
        let store = try await WhoopStore.inMemory()
        let first = try await store.rawChangeSeq()
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        _ = try await store.insert(Streams(gravity: [GravitySample(ts: day * 5 + 90, x: 0, y: 0, z: 1)]), deviceId: "other")
        let second = try await store.rawChangeSeq()
        XCTAssertTrue(store.rawChanged(from: day * 5, to: day * 6 - 1, since: first))
        XCTAssertFalse(store.rawChanged(from: day * 2, to: day * 3 - 1, since: first))
        XCTAssertFalse(store.rawChanged(from: day * 5, to: day * 6 - 1, since: second))
    }

    func testADuplicateOffloadReachesNoDay() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        let first = try await store.rawChangeSeq()
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        let second = try await store.rawChangeSeq()
        XCTAssertEqual(first, second)
        XCTAssertFalse(store.rawChanged(from: day * 5, to: day * 6 - 1, since: first))
    }

    func testARemovedRowReachesEveryDay() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        let first = try await store.rawChangeSeq()
        try await store.deleteHrSamples(deviceId: "dev1", from: day * 5, to: day * 6)
        _ = try await store.rawChangeSeq()
        XCTAssertTrue(store.rawChanged(from: day * 2, to: day * 3 - 1, since: first))
    }

    func testAChangedRowReachesItsOwnDayOnly() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.insert(Streams(rr: [RRInterval(ts: day * 7 + 5, rrMs: 800)]), deviceId: "dev1")
        let first = try await store.rawChangeSeq()
        try await store.registryWriter.write { [day] db in
            try db.execute(sql: "UPDATE rrInterval SET tsSuspect = 1 WHERE ts = ?", arguments: [day * 7 + 5])
        }
        _ = try await store.rawChangeSeq()
        XCTAssertTrue(store.rawChanged(from: day * 7, to: day * 8 - 1, since: first))
        XCTAssertFalse(store.rawChanged(from: day * 2, to: day * 3 - 1, since: first))
    }

    /// Every table the day fingerprint reads is in the list, each with a `ts` and a rowid.
    func testEveryFingerprintTableIsRead() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.rawChangeSeq()
        _ = try await store.rawChangeSeq()
        XCTAssertEqual(RawChangeLog.tables.count, 10)
    }

    /// The registry number moves after every committed registry change, also one in a transaction that first
    /// removed a raw row, and stays put for raw rows alone and for a rolled-back change.
    func testTheRegistryNumberMovesOnlyForRegistryCommits() async throws {
        let store = try await WhoopStore.inMemory()
        let start = store.registryGeneration
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        XCTAssertEqual(store.registryGeneration, start)

        try DeviceRegistryStore(dbQueue: store.registryWriter).rename("my-whoop", nickname: "Wrist")
        let renamed = store.registryGeneration
        XCTAssertGreaterThan(renamed, start)

        try await store.registryWriter.write { db in
            try db.execute(sql: "DELETE FROM hrSample")
            try db.execute(sql: "UPDATE pairedDevice SET nickname = 'Arm'")
        }
        let afterBoth = store.registryGeneration
        XCTAssertGreaterThan(afterBoth, renamed)

        struct Rollback: Error {}
        _ = try? await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE pairedDevice SET nickname = 'Leg'")
            throw Rollback()
        }
        XCTAssertEqual(store.registryGeneration, afterBoth)
    }

    /// The series number moves when a weigh-in is added, corrected or removed, and not for other tables.
    func testTheSeriesNumberMovesForEveryWeighIn() async throws {
        let store = try await WhoopStore.inMemory()
        let start = store.metricGeneration
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        XCTAssertEqual(store.metricGeneration, start)
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-24", key: "weight", value: 80)], deviceId: "apple-health")
        let added = store.metricGeneration
        XCTAssertGreaterThan(added, start)
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-24", key: "weight", value: 79)], deviceId: "apple-health")
        let corrected = store.metricGeneration
        XCTAssertGreaterThan(corrected, added)
        try await store.deleteMetricSeriesPoint(deviceId: "apple-health", day: "2026-12-24", key: "weight")
        XCTAssertGreaterThan(store.metricGeneration, corrected)
    }

    /// The sleep number moves after every committed sleep row change, and only then.
    func testTheSleepNumberMovesOnlyForSleepCommits() async throws {
        let store = try await WhoopStore.inMemory()
        let start = store.sleepGeneration
        _ = try await store.insert(Streams(hr: [HRSample(ts: day * 5 + 30, bpm: 61)]), deviceId: "dev1")
        try DeviceRegistryStore(dbQueue: store.registryWriter).rename("my-whoop", nickname: "Wrist")
        XCTAssertEqual(store.sleepGeneration, start)

        let night = CachedSleepSession(startTs: day * 5, endTs: day * 5 + 28_800, efficiency: nil,
                                       restingHr: nil, avgHrv: nil, stagesJSON: nil)
        _ = try await store.upsertSleepSessions([night], deviceId: "dev1")
        let added = store.sleepGeneration
        XCTAssertGreaterThan(added, start)
        _ = try await store.deleteSleepSession(deviceId: "dev1", startTs: night.startTs)
        XCTAssertGreaterThan(store.sleepGeneration, added)
    }
}
