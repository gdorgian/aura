import XCTest
import WhoopProtocol
@testable import WhoopStore

/// The nightly blood oxygen kept for a later comparison with a Fitbit: stored with the strap and method that
/// made it, out of every series an app screen, an export or Svea reads.
final class HeldSpo2StoreTests: XCTestCase {
    private func night(_ day: String, _ percent: Double, _ readings: Int, strap: String = "WHOOP 5.0") -> HeldSpo2Night {
        HeldSpo2Night(day: day, percent: percent, readings: readings, strap: strap, method: HeldSpo2Night.byte82Mean)
    }
    private func value(_ store: WhoopStore, _ key: String, _ day: String) async throws -> Double? {
        try await store.metricSeries(deviceId: WhoopStore.heldSpo2SourceId, key: key, from: day, to: day).first?.value
    }

    func testANightKeepsItsValueReadingsStrapAndMethod() async throws {
        let store = try await WhoopStore.inMemory()
        let written = try await store.holdSpo2Nights([night("2026-12-20", 96.42, 700)])
        XCTAssertEqual(written, 1)
        let percent = try await value(store, WhoopStore.heldSpo2Key, "2026-12-20")
        let readings = try await value(store, WhoopStore.heldSpo2ReadingsKey, "2026-12-20")
        let source = try await store.scoreInputSource(deviceId: WhoopStore.heldSpo2SourceId, day: "2026-12-20",
                                                      key: WhoopStore.heldSpo2Key)
        XCTAssertEqual(percent, 96.42)
        XCTAssertEqual(readings, 700)
        XCTAssertEqual(source, "WHOOP 5.0|byte82-mean-v1")
    }

    /// The raw rows go from the oldest on: a later score of half the night must not replace the whole one.
    func testOnlyANightWithMoreReadingsReplacesAHeldOne() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.holdSpo2Nights([night("2026-12-20", 96, 300)])
        try await store.holdSpo2Nights([night("2026-12-20", 97, 700)])
        let fewer = try await store.holdSpo2Nights([night("2026-12-20", 91, 200)])
        let same = try await store.holdSpo2Nights([night("2026-12-20", 97, 700)])
        let percent = try await value(store, WhoopStore.heldSpo2Key, "2026-12-20")
        XCTAssertEqual([fewer, same], [0, 0])
        XCTAssertEqual(percent, 97)
    }

    /// The two ways of reading the same night are held side by side, each with its own count and method.
    func testTheWindowRuleIsHeldBesideTheMean() async throws {
        let store = try await WhoopStore.inMemory()
        func window(_ percent: Double, _ windows: Int) -> HeldSpo2Night {
            HeldSpo2Night(day: "2026-12-20", percent: percent, readings: windows, strap: "WHOOP 5.0",
                          method: HeldSpo2Night.byte82Window)
        }
        try await store.holdSpo2Nights([night("2026-12-20", 96.4, 700)])
        let first = try await store.holdSpo2Nights([night("2026-12-20", 96.4, 700), window(95.5, 20)])
        let fewer = try await store.holdSpo2Nights([window(91, 9)])
        XCTAssertEqual([first, fewer], [1, 0])
        let mean = try await value(store, WhoopStore.heldSpo2Key, "2026-12-20")
        let ruled = try await value(store, WhoopStore.heldSpo2WindowKey, "2026-12-20")
        let windows = try await value(store, WhoopStore.heldSpo2WindowReadingsKey, "2026-12-20")
        let source = try await store.scoreInputSource(deviceId: WhoopStore.heldSpo2SourceId, day: "2026-12-20",
                                                      key: WhoopStore.heldSpo2WindowKey)
        XCTAssertEqual([mean, ruled, windows], [96.4, 95.5, 20])
        XCTAssertEqual(source, "WHOOP 5.0|byte82-window-v1")
    }

    func testARescoreKeepsTheStrapAndMethodOfAHeldNight() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.holdSpo2Nights([night("2026-12-20", 96, 300)])
        try await store.persistComputedScores(
            dailyMetrics: [DailyMetric(day: "2026-12-20", totalSleepMin: 480, efficiency: 0.9, deepMin: 90, remMin: 90,
                                       lightMin: 300, disturbances: 0, restingHr: 60, avgHrv: 40, recovery: 60,
                                       strain: nil, exerciseCount: nil)],
            metricPoints: [], provenance: [], deviceId: "my-whoop-noop", from: "2026-12-01", to: "2026-12-21")
        let source = try await store.scoreInputSource(deviceId: WhoopStore.heldSpo2SourceId, day: "2026-12-20",
                                                      key: WhoopStore.heldSpo2Key)
        XCTAssertEqual(source, "WHOOP 5.0|byte82-mean-v1")
    }

    /// Every series the screens, the CSV export and Apple Health read is keyed by the strap's id, its computed id
    /// or an import's; none of them gains a key, and no source answers for the key the setting shows.
    func testAHeldNightIsInNoSeriesTheAppReads() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.holdSpo2Nights([night("2026-12-20", 96, 300)])
        for id in ["my-whoop", "my-whoop-noop", "apple-health", "fitbit-health"] {
            let keys = try await store.metricKeys(deviceId: id)
            XCTAssertEqual(keys, [], id)
        }
        for key in ["spo2_candidate", "spo2", "spo2_pct"] {
            let sources = try await store.metricSources(key: key)
            XCTAssertEqual(sources, [], key)
        }
        let days = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: "2026-12-01", to: "2026-12-31")
        XCTAssertEqual(days.count, 0)
    }

    func testAFullResetFindsAndRemovesHeldNights() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.holdSpo2Nights([night("2026-12-20", 96, 300)])
        let ids = try await store.recordedDeviceIds()
        XCTAssertTrue(ids.contains(WhoopStore.heldSpo2SourceId))
        try await store.deleteAllData(deviceId: WhoopStore.heldSpo2SourceId)
        let percent = try await value(store, WhoopStore.heldSpo2Key, "2026-12-20")
        XCTAssertNil(percent)
    }

    func testTheOldestKeptSecond() async throws {
        let store = try await WhoopStore.inMemory()
        let none = try await store.oldestV18AuxTs(deviceId: "dev1")
        XCTAssertNil(none)
        _ = try await store.insert(Streams(v18Aux: [300, 100, 200].map { V18AuxSample(ts: $0, auxByte82: 96) }), deviceId: "dev1")
        let oldest = try await store.oldestV18AuxTs(deviceId: "dev1")
        XCTAssertEqual(oldest, 100)
    }

    /// What a night costs the rescore: an 8 h read of the extra fields, out of a week of them, and a held night
    /// that brings nothing new. Printed; the bound is only there to catch a scan of the whole table.
    func testCostOfOneNight() async throws {
        let store = try await WhoopStore.inMemory()
        for block in 0..<7 {
            let rows = (0..<28_800).map { i in
                V18AuxSample(ts: block * 86_400 + i, recordIndex: i, rrCount: 1, hrQualityFlags: 141, heartRateAlt: 55,
                             statusWord: 1_792, auxByte82: i % 1_200 < 30 ? 96 : 0, opticalAmpA: 30, opticalAmpB: 30)
            }
            _ = try await store.insert(Streams(v18Aux: rows), deviceId: "dev1")
        }
        try await store.holdSpo2Nights([night("2026-12-20", 96, 300)])
        var start = Date()
        let read = try await store.v18AuxSamples(deviceId: "dev1", from: 3 * 86_400, to: 3 * 86_400 + 28_799)
        let readMs = Date().timeIntervalSince(start) * 1_000
        start = Date()
        try await store.holdSpo2Nights([night("2026-12-20", 96, 300)])
        let holdMs = Date().timeIntervalSince(start) * 1_000
        print("held SpO2 cost: night read \(read.count) rows \(readMs) ms, unchanged hold \(holdMs) ms")
        XCTAssertEqual(read.count, 28_800)
        XCTAssertLessThan(readMs, 5_000)
    }
}
