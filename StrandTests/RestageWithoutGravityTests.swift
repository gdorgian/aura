import XCTest
import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// An edited night over heart rate with no motion is staged from heart rate and R-R, not called awake.
///
/// A 5/MG whose history offload stopped keeps only live heart rate and R-R. The day scan finds the night
/// from heart rate alone, but late; moving the bed time earlier used to refuse the restage for want of
/// motion, and the reclip called every added minute awake.
@MainActor
final class RestageWithoutGravityTests: XCTestCase {
    private let strap = "my-whoop"
    private let computed = "my-whoop-noop"
    private var bed: Int { (Int(Date().timeIntervalSince1970) - 20 * 3_600) / 60 * 60 }
    private var detectedStart: Int { bed + 5 * 3_600 }
    private var wake: Int { bed + 7 * 3_600 }

    /// A sleeping heart rate at 1 Hz with the R-R it implies, and no motion stream at all.
    private func sleepingStreams(from: Int, to: Int) -> Streams {
        var hr: [HRSample] = [], rr: [RRInterval] = []
        for t in from..<to {
            let phase = Double(t - from) / 5_400.0 * 2 * .pi
            let bpm = 56.0 + 3.0 * sin(phase) + Double((t * 7) % 3) - 1.0
            hr.append(HRSample(ts: t, bpm: Int(bpm.rounded())))
            rr.append(RRInterval(ts: t, rrMs: Int((60_000.0 / bpm).rounded()) + (t % 5) * 6 - 12))
        }
        return Streams(hr: hr, rr: rr)
    }

    private func wakeMinutes(_ json: String?, from: Int, to: Int) -> Int {
        AnalyticsEngine.decodeStages(json).filter { $0.stage == "wake" }
            .map { max(0, min($0.end, to) - max($0.start, from)) }.reduce(0, +) / 60
    }

    private func repo(_ store: WhoopStore, deviceId: String = "my-whoop") -> Repository {
        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)
        return repo
    }

    func testAnEarlierBedTimeOverHeartRateWithoutMotionIsStagedNotCalledAwake() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: strap, mac: nil, name: "WHOOP")
        try await store.insert(sleepingStreams(from: bed - 3_600, to: wake + 600), deviceId: strap)
        let stages = "[{\"start\":\(detectedStart),\"end\":\(wake),\"stage\":\"light\"}]"
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: detectedStart, endTs: wake, efficiency: 1.0, restingHr: nil, avgHrv: nil,
                                stagesJSON: stages)],
            deviceId: computed)

        await repo(store).editSleepTimes(detectedStartTs: detectedStart, oldEndTs: wake, storedStagesJSON: stages,
                                         newStartTs: bed, newEndTs: wake)

        let rows = try await store.sleepSessions(deviceId: computed, from: detectedStart - 10,
                                                 to: detectedStart + 10, limit: 4)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.effectiveStartTs, bed)
        XCTAssertLessThan(wakeMinutes(row.stagesJSON, from: bed, to: detectedStart), 60,
                          "the five hours the bed time added carry heart rate and must be staged, not called awake")
    }

    func testHeartRateInFewerThanHalfTheMinutesKeepsTheReclip() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: strap, mac: nil, name: "WHOOP")
        // Two hours of heart rate in a seven-hour window: too thin to stage the rest from.
        try await store.insert(sleepingStreams(from: detectedStart, to: wake), deviceId: strap)
        let stages = "[{\"start\":\(detectedStart),\"end\":\(wake),\"stage\":\"light\"}]"
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: detectedStart, endTs: wake, efficiency: 1.0, restingHr: nil, avgHrv: nil,
                                stagesJSON: stages)],
            deviceId: computed)

        await repo(store).editSleepTimes(detectedStartTs: detectedStart, oldEndTs: wake, storedStagesJSON: stages,
                                         newStartTs: bed, newEndTs: wake)

        let rows = try await store.sleepSessions(deviceId: computed, from: detectedStart - 10,
                                                 to: detectedStart + 10, limit: 4)
        let row = try XCTUnwrap(rows.first)
        XCTAssertGreaterThan(wakeMinutes(row.stagesJSON, from: bed, to: detectedStart), 240,
                             "without heart rate over the added hours the reclip stands")
    }

    /// A window the guard refuses and a night whose key moved change nothing, and say so.
    func testAnEditThatCannotBeSavedReportsIt() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: strap, mac: nil, name: "WHOOP")
        let stages = "[{\"start\":\(detectedStart),\"end\":\(wake),\"stage\":\"light\"}]"
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: detectedStart, endTs: wake, efficiency: 1.0, restingHr: nil, avgHrv: nil,
                                stagesJSON: stages)],
            deviceId: computed)
        let nights = repo(store)
        let refused = await nights.editSleepTimes(detectedStartTs: detectedStart, oldEndTs: wake, storedStagesJSON: stages,
                                                newStartTs: wake, newEndTs: bed)
        XCTAssertFalse(refused, "an inverted window")
        let missing = await nights.editSleepTimes(detectedStartTs: detectedStart + 60, oldEndTs: wake,
                                                storedStagesJSON: stages, newStartTs: bed, newEndTs: wake)
        XCTAssertFalse(missing, "no night starts there any more")
        let reset = await nights.resetSleepEdit(detectedStartTs: detectedStart, endTs: wake)
        XCTAssertFalse(reset, "a night nobody edited has nothing to reset")
        let saved = await nights.editSleepTimes(detectedStartTs: detectedStart, oldEndTs: wake, storedStagesJSON: stages,
                                              newStartTs: bed, newEndTs: wake)
        XCTAssertTrue(saved)
    }

    /// A ring or a band brings its own stages: heart rate without motion there keeps the reclip.
    func testANonWhoopDeviceKeepsTheReclip() async throws {
        let ring = "oura-test"
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: ring, mac: nil, name: "Oura")
        try await store.insert(sleepingStreams(from: bed - 3_600, to: wake + 600), deviceId: ring)
        let stages = "[{\"start\":\(detectedStart),\"end\":\(wake),\"stage\":\"light\"}]"
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: detectedStart, endTs: wake, efficiency: 1.0, restingHr: nil, avgHrv: nil,
                                stagesJSON: stages)],
            deviceId: ring + "-noop")

        await repo(store, deviceId: ring).editSleepTimes(detectedStartTs: detectedStart, oldEndTs: wake,
                                                         storedStagesJSON: stages, newStartTs: bed, newEndTs: wake)

        let rows = try await store.sleepSessions(deviceId: ring + "-noop", from: detectedStart - 10,
                                                 to: detectedStart + 10, limit: 4)
        let row = try XCTUnwrap(rows.first)
        XCTAssertGreaterThan(wakeMinutes(row.stagesJSON, from: bed, to: detectedStart), 240)
    }
}
