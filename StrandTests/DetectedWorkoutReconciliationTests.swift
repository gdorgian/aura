import XCTest
import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// #1735/#2187: the analytics detector may enrich workouts the user already logged, but the opt-in
/// confirmation card is the only path that creates a new visible automatic workout. A scoring pass must
/// therefore preserve legacy `sport="detected"` history verbatim, avoid inserting a fresh generic row,
/// and keep the useful overlap backfill for real manual/imported sessions.
@MainActor
final class DetectedWorkoutReconciliationTests: XCTestCase {
    private let deviceId = "my-whoop"

    private func withPreferences(_ body: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "profile.dateOfBirth", "profile.age", "profile.sex", "profile.weightKg",
            "profile.heightCm", "profile.hrMaxOverride", "profile.stepTicksPerStep",
            "noop.hrvBaselineEpoch", "noop.recoveryBaselineEpoch", UnitPrefs.hrvWindowKey,
            DayCycleMode.storageKey,
            PuffinExperiment.experimentalSleepV2Key, PuffinExperiment.motionAwareWakeKey,
            PuffinExperiment.autoDetectWorkoutsKey,
            WorkoutSource.dismissedDefaultsKey, "workouts.autoDetectDismissed",
        ]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        // The re-score flags live in their own store.
        let rescore = RescoreBackgroundScheduler.store
        // The pass's two marks live there too.
        let rescoreKeys = [RescoreBackgroundScheduler.owedKey, RescoreBackgroundScheduler.owedTokenKey,
                           RescoreBackgroundScheduler.lastPassSecondsKey,
                           "noop.analyzeWatermark", "analyzeRecent.stepsGravityMark.v1",
                           "analyzeRecent.stepsMotionCache.v1"]
        let savedRescore = rescoreKeys.map { ($0, rescore.object(forKey: $0)) }
        defer {
            for (key, value) in savedRescore {
                if let value { rescore.set(value, forKey: key) } else { rescore.removeObject(forKey: key) }
            }
        }
        for key in rescoreKeys { rescore.removeObject(forKey: key) }
        defer {
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        for key in keys { defaults.removeObject(forKey: key) }
        defaults.set(DayCycleMode.midnight.rawValue, forKey: DayCycleMode.storageKey)
        defaults.set(true, forKey: PuffinExperiment.experimentalSleepV2Key)
        defaults.set(false, forKey: PuffinExperiment.motionAwareWakeKey)
        defaults.set(false, forKey: PuffinExperiment.autoDetectWorkoutsKey)
        try await body()
    }

    private func activeBlock(start: Int, seconds: Int) -> (hr: [HRSample], gravity: [GravitySample]) {
        let hr = (0..<seconds).map { HRSample(ts: start + $0, bpm: 150) }
        let gravity = (0..<seconds).map { second in
            GravitySample(ts: start + second, x: second.isMultiple(of: 2) ? -0.6 : 0.6, y: 0, z: 1)
        }
        return (hr, gravity)
    }

    func testLegacyRowsAreRemovedFromTheirArchivedComputedOwner() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let archivedComputedId = "whoop-archived-noop"
            let relabelled = WorkoutRow(
                startTs: 1_000, endTs: 1_900, sport: "detected", source: archivedComputedId,
                durationS: 900, energyKcal: 50, avgHr: 130, maxHr: 150, strain: 5,
                distanceM: nil, zonesJSON: nil, notes: "legacy", steps: nil, kcalTyped: nil, avgHrTyped: nil)
            let dismissed = WorkoutRow(
                startTs: 3_000, endTs: 3_900, sport: "detected", source: archivedComputedId,
                durationS: 900, energyKcal: 60, avgHr: 135, maxHr: 155, strain: 6,
                distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
            _ = try await store.upsertWorkouts([relabelled, dismissed], deviceId: archivedComputedId)

            let repo = Repository(deviceId: deviceId)
            repo.setStoreForTesting(store)
            await repo.relabelDetected(relabelled, sport: "Cycling")
            await repo.dismissDetected(dismissed)

            let archivedRows = try await store.workouts(
                deviceId: archivedComputedId, from: 0, to: 10_000, limit: 100)
            XCTAssertTrue(archivedRows.isEmpty,
                          "explicit actions must delete the row from its archived owning namespace")
            let activeRows = try await store.workouts(
                deviceId: deviceId, from: 0, to: 10_000, limit: 100)
            let manual = try XCTUnwrap(activeRows.first)
            XCTAssertEqual(manual.sport, "Cycling")
            XCTAssertEqual(manual.source, "manual")
            XCTAssertEqual(manual.notes, relabelled.notes)
            XCTAssertEqual(
                Set(UserDefaults.standard.stringArray(forKey: WorkoutSource.dismissedDefaultsKey) ?? []),
                Set(["1000:1900", "3000:3900"]),
                "relabel and dismiss must retain suppression markers for their original spans")
        }
    }

    func testMovedManualEditPersistsReplacementAndRetiresOriginalKey() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let original = WorkoutRow(
                startTs: 1_000, endTs: 1_900, sport: "Running", source: "manual",
                durationS: 900, energyKcal: 50, avgHr: 130, maxHr: 150, strain: 5,
                distanceM: nil, zonesJSON: nil, notes: "original", steps: nil, kcalTyped: nil, avgHrTyped: nil)
            let moved = WorkoutRow(
                startTs: 1_060, endTs: 1_960, sport: "Cycling", source: "manual",
                durationS: 900, energyKcal: 50, avgHr: 130, maxHr: 150, strain: 5,
                distanceM: nil, zonesJSON: nil, notes: "edited", steps: nil, kcalTyped: nil, avgHrTyped: nil)
            _ = try await store.upsertWorkouts([original], deviceId: deviceId)

            let repo = Repository(deviceId: deviceId)
            repo.setStoreForTesting(store)
            await repo.saveManualWorkout(moved, replacing: original)

            let rows = try await store.workouts(deviceId: deviceId, from: 0, to: 10_000, limit: 100)
            XCTAssertEqual(rows, [moved],
                           "a successful moved edit must leave only the replacement natural key")
        }
    }

    func testMergePersistsReplacementBeforeRetiringOriginals() async throws {
        let store = try await WhoopStore.inMemory()
        let first = WorkoutRow(
            startTs: 1_000, endTs: 1_900, sport: "Running", source: "manual",
            durationS: 900, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
            distanceM: nil, zonesJSON: nil, notes: "first", steps: nil, kcalTyped: nil, avgHrTyped: nil)
        let second = WorkoutRow(
            startTs: 1_800, endTs: 2_700, sport: "Running", source: "manual",
            durationS: 900, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
            distanceM: nil, zonesJSON: nil, notes: "second", steps: nil, kcalTyped: nil, avgHrTyped: nil)
        let merged = WorkoutRow(
            startTs: 900, endTs: 2_700, sport: "Running", source: "manual",
            durationS: 1_800, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
            distanceM: nil, zonesJSON: nil, notes: "merged", steps: nil, kcalTyped: nil, avgHrTyped: nil)
        _ = try await store.upsertWorkouts([first, second], deviceId: deviceId)

        let repo = Repository(deviceId: deviceId)
        repo.setStoreForTesting(store)
        await repo.mergeWorkouts([first, second], into: merged)

        let rows = try await store.workouts(deviceId: deviceId, from: 0, to: 10_000, limit: 100)
        XCTAssertEqual(rows, [merged], "a successful merge must leave only the durable replacement")
    }
    func testScoringPreservesLegacyDetectionsCreatesNoNewRowsAndBackfillsRealOverlap() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let now = Int(Date().timeIntervalSince1970)
            let offset = TimeZone.current.secondsFromGMT()
            let dayStart = IntelligenceEngine.midnightLocal(now, offsetSec: offset) - 86_400
            let firstStart = dayStart + 10 * 3_600
            let secondStart = dayStart + 14 * 3_600
            let duration = 20 * 60

            let rest = (0..<10 * 60).map { HRSample(ts: dayStart + 8 * 3_600 + $0, bpm: 60) }
            let first = activeBlock(start: firstStart, seconds: duration)
            let second = activeBlock(start: secondStart, seconds: duration)
            _ = try await store.insert(
                Streams(hr: rest + first.hr + second.hr, gravity: first.gravity + second.gravity),
                deviceId: deviceId)

            let legacy = WorkoutRow(
                startTs: dayStart + 18 * 3_600, endTs: dayStart + 19 * 3_600,
                sport: "detected", source: deviceId + "-noop", durationS: 3_600,
                energyKcal: 321, avgHr: 133, maxHr: 172, strain: 11.5,
                distanceM: nil, zonesJSON: nil, notes: "legacy", steps: nil, kcalTyped: nil, avgHrTyped: nil)
            _ = try await store.upsertWorkouts([legacy], deviceId: deviceId + "-noop")

            let manual = WorkoutRow(
                startTs: secondStart + 30, endTs: secondStart + duration - 30,
                sport: "Cycling", source: "manual", durationS: Double(duration - 60),
                energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                distanceM: 8_000, zonesJSON: nil, notes: "kept", steps: nil, kcalTyped: nil, avgHrTyped: nil)
            _ = try await store.upsertWorkouts([manual], deviceId: deviceId)

            let repo = Repository(deviceId: deviceId)
            repo.setStoreForTesting(store)
            let engine = IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: deviceId)

            await engine.analyzeRecent(maxDays: 2, force: true)

            let detected = try await store.workouts(
                deviceId: deviceId + "-noop", from: dayStart, to: dayStart + 86_399, limit: 100)
            XCTAssertEqual(detected, [legacy],
                           "a rescore must preserve old detected history and must not insert a fresh row")

            let real = try await store.workouts(
                deviceId: deviceId, from: dayStart, to: dayStart + 86_399, limit: 100)
            let enriched = try XCTUnwrap(real.first { $0.startTs == manual.startTs && $0.sport == manual.sport })
            XCTAssertEqual(enriched.source, manual.source)
            XCTAssertEqual(enriched.distanceM, manual.distanceM)
            XCTAssertEqual(enriched.notes, manual.notes)
            XCTAssertNotNil(enriched.avgHr, "the detector must still enrich a real overlapping workout")
            XCTAssertNotNil(enriched.maxHr)
            XCTAssertNotNil(enriched.strain)
        }
    }
}
