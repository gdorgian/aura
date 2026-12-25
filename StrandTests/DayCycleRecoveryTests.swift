import XCTest
import StrandAnalytics
import WhoopStore
import WhoopProtocol
@testable import NOOP_Staging

@MainActor
final class DayCycleRecoveryTests: XCTestCase {
    private enum ReadFailure: Error { case injected }

    func testApplyingCycleStepsPreservesUnrelatedDailyColumns() {
        let daily = DailyMetric(
            day: "2026-09-04", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
            lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil,
            strain: nil, exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil,
            steps: 10, activeKcalEst: nil, skinTempC: 34.2, sleepHrOnly: true)
        let result = DayCycleIntelligenceIntegration.Result(
            stepsByWakeDay: [daily.day: 42], strainByWakeDay: [daily.day: 61],
            caloriesByWakeDay: [daily.day: 1_840], workoutCountByWakeDay: [daily.day: 2],
            onsetByWakeDay: [daily.day: 1_788_472_800], firstWakeDay: daily.day,
            markerUpdate: .preserve)

        let updated = DayCycleIntelligenceIntegration.applying(result, to: daily)

        XCTAssertEqual(updated.steps, 42)
        XCTAssertEqual(updated.strain, 61)
        XCTAssertEqual(updated.activeKcalEst, 1_840)
        XCTAssertEqual(updated.exerciseCount, 2)
        XCTAssertEqual(updated.skinTempC, 34.2)
        XCTAssertEqual(updated.sleepHrOnly, true)
    }

    private func calendarDaily(_ day: String) -> DailyMetric {
        DailyMetric(
            day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
            lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil,
            strain: 9.4, exerciseCount: 1, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil,
            steps: 6_200, activeKcalEst: 480)
    }

    /// A day after the first cycle with no window filed under it keeps its calendar-day values.
    func testApplyingKeepsCalendarValuesWhenTheDayHasNoCycleWindow() {
        let daily = calendarDaily("2026-12-16")
        let result = DayCycleIntelligenceIntegration.Result(
            stepsByWakeDay: ["2026-12-15": 8_000], strainByWakeDay: ["2026-12-15": 12],
            caloriesByWakeDay: ["2026-12-15": 700], workoutCountByWakeDay: ["2026-12-15": 2],
            onsetByWakeDay: ["2026-12-15": 1_797_285_600], firstWakeDay: "2026-12-10",
            markerUpdate: .preserve)

        let updated = DayCycleIntelligenceIntegration.applying(result, to: daily)

        XCTAssertEqual(updated.strain, 9.4)
        XCTAssertEqual(updated.steps, 6_200)
        XCTAssertEqual(updated.activeKcalEst, 480)
        XCTAssertEqual(updated.exerciseCount, 1)
    }

    /// A day with a cycle window takes the cycle values, also a cycle value that is missing.
    func testApplyingUsesCycleValuesWhenTheDayHasACycleWindow() {
        let daily = calendarDaily("2026-12-15")
        let result = DayCycleIntelligenceIntegration.Result(
            stepsByWakeDay: ["2026-12-15": 8_000], strainByWakeDay: ["2026-12-15": 12],
            caloriesByWakeDay: [:], workoutCountByWakeDay: ["2026-12-15": 2],
            onsetByWakeDay: ["2026-12-15": 1_797_285_600], firstWakeDay: "2026-12-10",
            markerUpdate: .preserve)

        let updated = DayCycleIntelligenceIntegration.applying(result, to: daily)

        XCTAssertEqual(updated.strain, 12)
        XCTAssertEqual(updated.steps, 8_000)
        XCTAssertNil(updated.activeKcalEst)
        XCTAssertEqual(updated.exerciseCount, 2)
    }

    /// The newest night is 40 h+ old: one synthetic window runs from the first midnight 18 h after it up to
    /// now, filed under that midnight's day. Later days, today too, get no window and keep their calendar
    /// values; the night's day still shows its cycle.
    func testApplyingAfterAFortyHourNightGapKeepsTodaysCalendarValues() async throws {
        let store = try await WhoopStore.inMemory()
        let onset = 1_788_472_800 // 2026-09-03 22:00 UTC.
        let end = onset + 8 * 3_600
        let now = onset + 70 * 3_600 // 2026-09-06 20:00 UTC: the night is 70 h old.
        let samples = (0..<600).map { HRSample(ts: end + $0, bpm: 150) }
        _ = try await store.insert(Streams(hr: samples), deviceId: "strap")
        let nightDay = DailyMetric(
            day: "2026-09-04", totalSleepMin: 480, efficiency: 95, deepMin: nil, remMin: nil,
            lightMin: nil, disturbances: nil, restingHr: 50, avgHrv: nil, recovery: nil,
            strain: nil, exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil,
            steps: nil, activeKcalEst: nil)
        let night = DayCycleIntelligenceIntegration.Night(daily: nightDay,
            sleeps: [.init(startTs: onset, endTs: end, efficiency: 95, restingHr: 50,
                           avgHrv: nil, stagesJSON: nil)], workouts: [], owner: "strap")
        let result = await DayCycleIntelligenceIntegration.compute(
            nights: [night], editedRows: [], store: store,
            candidates: [(owner: "strap", priority: 0)], physiologyOwners: ["strap"], workouts: [],
            windowStart: onset, now: now, offsetSec: 0, habitualMidsleepSec: nil, ticksPerStep: 1,
            mode: .sleepOnset, cache: DayCycleIntelligenceIntegration.Cache(), profile: UserProfile(),
            maxHROverride: 185, effortMethod: .edwards)
        let today = calendarDaily("2026-09-06")
        XCTAssertEqual(result.onsetByWakeDay["2026-09-05"], onset + 26 * 3_600) // 2026-09-05 00:00 UTC.
        XCTAssertNil(result.onsetByWakeDay[today.day])
        XCTAssertNotNil(result.strainByWakeDay[nightDay.day])

        let updated = DayCycleIntelligenceIntegration.applying(result, to: today)

        XCTAssertEqual(updated.strain, 9.4)
        XCTAssertEqual(updated.steps, 6_200)
        XCTAssertEqual(updated.activeKcalEst, 480)
        XCTAssertEqual(DayCycleIntelligenceIntegration.applying(result, to: nightDay).strain,
                       result.strainByWakeDay[nightDay.day])
    }

    func testDefaultCycleUsesSharedDailyRecipeAndInvalidatesRecipeCache() async throws {
        let store = try await WhoopStore.inMemory()
        let onset = 1_788_472_800 // 2026-09-03 22:00 UTC, followed by an eight-hour main sleep.
        let end = onset + 8 * 3_600
        let now = onset + 10 * 3_600
        let samples = (0..<600).map { HRSample(ts: end + $0, bpm: 150) }
        _ = try await store.insert(Streams(hr: samples), deviceId: "strap")
        let daily = DailyMetric(
            day: "2026-09-04", totalSleepMin: 480, efficiency: 95, deepMin: nil, remMin: nil,
            lightMin: nil, disturbances: nil, restingHr: 50, avgHrv: nil, recovery: nil,
            strain: 83, exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil,
            steps: nil, activeKcalEst: nil)
        let night = DayCycleIntelligenceIntegration.Night(daily: daily,
            sleeps: [.init(startTs: onset, endTs: end, efficiency: 95, restingHr: 50,
                           avgHrv: nil, stagesJSON: nil)], workouts: [], owner: "strap")
        let tables = MadeUpModel()
        let cache = DayCycleIntelligenceIntegration.Cache()
        let mode = DayCycleMode.persisted(nil)
        XCTAssertEqual(mode, .sleepOnset)
        func compute(_ tables: (any StrainModel)?) async -> DayCycleIntelligenceIntegration.Result {
            await DayCycleIntelligenceIntegration.compute(
                nights: [night], editedRows: [], store: store,
                candidates: [(owner: "strap", priority: 0)], physiologyOwners: ["strap"], workouts: [],
                windowStart: onset, now: now, offsetSec: 0, habitualMidsleepSec: nil, ticksPerStep: 1,
                mode: mode, cache: cache, profile: UserProfile(), maxHROverride: 185,
                effortMethod: .edwards, strainTables: tables)
        }
        let exact = await compute(tables)
        let expected = try XCTUnwrap(DayStrainScorer.score(samples, maxHR: 185, restingHR: 50,
                                                         tables: tables, endTimestamp: Double(now)))
        XCTAssertEqual(expected, 10 * 100 / 21, accuracy: 1e-12)
        XCTAssertEqual(exact.strainByWakeDay[daily.day], expected)
        XCTAssertEqual(DayCycleIntelligenceIntegration.applying(exact, to: daily).strain, expected)

        // Reuse the same raw rows, cycle and cache with the tables removed. The old method must
        // replace the cached value even though the raw-data witness has not changed.
        let independent = await compute(nil)
        let fallback = DayStrainScorer.score(samples, maxHR: 185, restingHR: 50, tables: nil, endTimestamp: Double(now))
        XCTAssertNotEqual(fallback, expected)
        XCTAssertEqual(independent.strainByWakeDay[daily.day], fallback)
    }

    func testCycleWindowEndControlsTheFinalReadingAndInvalidatesTheOpenCycleCache() async throws {
        let store = try await WhoopStore.inMemory()
        let onset = 1_788_472_800
        let wake = onset + 8 * 3_600
        let samples = [HRSample(ts: wake, bpm: 150), HRSample(ts: wake + 1, bpm: 150)]
        _ = try await store.insert(Streams(hr: samples), deviceId: "strap")
        let daily = DailyMetric(
            day: "2026-09-04", totalSleepMin: 480, efficiency: 95, deepMin: nil, remMin: nil,
            lightMin: nil, disturbances: nil, restingHr: 50, avgHrv: nil, recovery: nil,
            strain: nil, exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil,
            steps: nil, activeKcalEst: nil)
        let night = DayCycleIntelligenceIntegration.Night(daily: daily,
            sleeps: [.init(startTs: onset, endTs: wake, efficiency: 95, restingHr: 50,
                           avgHrv: nil, stagesJSON: nil)], workouts: [], owner: "strap")
        // Reads 10 once the final reading has had three seconds to count, 0 before that.
        let tables = MadeUpModel(day: { hr, end in
            guard let last = hr.last, let end else { return nil }
            return end - Double(last.ts) >= 3 ? 10 : 0
        })
        let cache = DayCycleIntelligenceIntegration.Cache()
        func compute(now: Int) async -> DayCycleIntelligenceIntegration.Result {
            await DayCycleIntelligenceIntegration.compute(
                nights: [night], editedRows: [], store: store,
                candidates: [(owner: "strap", priority: 0)], physiologyOwners: ["strap"], workouts: [],
                windowStart: onset, now: now, offsetSec: 0, habitualMidsleepSec: nil, ticksPerStep: 1,
                mode: .sleepOnset, cache: cache, profile: UserProfile(), maxHROverride: 185,
                effortMethod: .edwards, strainTables: tables)
        }
        // Both reads see the same two rows; only the exclusive end moves.
        let justRead = await compute(now: wake + 2)
        let finalized = await compute(now: wake + 4)
        XCTAssertEqual(justRead.strainByWakeDay[daily.day], 0)
        XCTAssertEqual(finalized.strainByWakeDay[daily.day], 10 * 100 / 21)
    }

    func testBoundaryRecoveryPropagatesSessionReadFailure() async {
        let reader = DayCycleIntelligenceIntegration.BoundaryRecoveryReader(
            sleepSessions: { _, _, _ in throw ReadFailure.injected },
            markers: { _, _, _ in XCTFail("marker read must not follow a failed session read"); return [] })

        do {
            _ = try await DayCycleIntelligenceIntegration.recover(
                candidates: [(owner: "strap", priority: 0)], reader: reader,
                claimedDays: [], windowStart: 1_700_000_000, now: 1_700_086_400,
                offsetSec: 0, habitualMidsleepSec: nil)
            XCTFail("expected recovery to fail closed")
        } catch ReadFailure.injected {
            // Expected: callers can distinguish an unread namespace from an authoritative empty one.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testBoundaryRecoveryPropagatesMarkerReadFailure() async {
        let reader = DayCycleIntelligenceIntegration.BoundaryRecoveryReader(
            sleepSessions: { _, _, _ in [] },
            markers: { _, _, _ in throw ReadFailure.injected })

        do {
            _ = try await DayCycleIntelligenceIntegration.recover(
                candidates: [(owner: "strap", priority: 0)], reader: reader,
                claimedDays: [], windowStart: 1_700_000_000, now: 1_700_086_400,
                offsetSec: 0, habitualMidsleepSec: nil)
            XCTFail("expected recovery to fail closed")
        } catch ReadFailure.injected {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testComputePreservesMarkersWhenRecoveryCannotBeRead() async throws {
        let store = try await WhoopStore.inMemory()
        let reader = DayCycleIntelligenceIntegration.BoundaryRecoveryReader(
            sleepSessions: { _, _, _ in throw ReadFailure.injected },
            markers: { _, _, _ in XCTFail("marker read must not follow a failed session read"); return [] })

        let result = await DayCycleIntelligenceIntegration.compute(
            nights: [], editedRows: [], store: store,
            candidates: [(owner: "strap", priority: 0)],
            physiologyOwners: ["strap"], workouts: [],
            windowStart: 1_700_000_000, now: 1_700_086_400, offsetSec: 0,
            habitualMidsleepSec: nil, ticksPerStep: 1, mode: .sleepOnset,
            cache: DayCycleIntelligenceIntegration.Cache(), profile: UserProfile(),
            maxHROverride: nil, effortMethod: .edwards, recoveryReader: reader)

        guard case .preserve = result.markerUpdate else {
            return XCTFail("an unread marker namespace must never become an authoritative replacement")
        }
        XCTAssertTrue(result.stepsByWakeDay.isEmpty)
        XCTAssertTrue(result.onsetByWakeDay.isEmpty)
    }

    func testPass2SkinTempDeviationBeforeRecoveryScoring() throws {
        let daily = recoveryDailyFixture()
        let baselines = AnalyticsEngine.ProfileBaselines(
            hrv: recoveryBaseline(50, spread: 6), skinTemp: recoveryBaseline(34.5, spread: 0.4))
        let withoutSkin = expectedRecovery(daily, baselines: baselines, skinDev: nil)

        for (nightly, deviation) in [(34.804, 0.3), (34.196, -0.3)] {
            let result = IntelligenceEngine.recomputeRecoveryDaily(
                daily, nightlySkinTempC: nightly, baselines: baselines)
            let expected = try XCTUnwrap(expectedRecovery(daily, baselines: baselines, skinDev: deviation))
            XCTAssertNotEqual(expected, withoutSkin)
            XCTAssertEqual(result.recovery, expected)
            XCTAssertEqual(result.skinTempDevC, deviation)
            XCTAssertEqual(result.skinTempC, nightly)
            // Undo only the three intended substitutions; every other daily field must survive.
            XCTAssertEqual(result.with(recovery: daily.recovery, skinTempDevC: daily.skinTempDevC,
                                       skinTempC: daily.skinTempC), daily)
        }
    }

    /// Cycle tracking: on a luteal night the usual rise is taken off before scoring, the stored deviation stays as
    /// measured, and without a shift the score is exactly as before.
    func testLutealShiftScoresOnlyTheWarmthAboveIt() throws {
        let daily = recoveryDailyFixture()
        let baselines = AnalyticsEngine.ProfileBaselines(
            hrv: recoveryBaseline(50, spread: 6), skinTemp: recoveryBaseline(34.5, spread: 0.4))
        let plain = IntelligenceEngine.recomputeRecoveryDaily(daily, nightlySkinTempC: 34.804, baselines: baselines)
        let none = IntelligenceEngine.recomputeRecoveryDaily(daily, nightlySkinTempC: 34.804, baselines: baselines,
                                                             lutealShiftC: nil)
        XCTAssertEqual(none, plain)
        let luteal = IntelligenceEngine.recomputeRecoveryDaily(daily, nightlySkinTempC: 34.804, baselines: baselines,
                                                               lutealShiftC: 0.3)
        XCTAssertEqual(luteal.skinTempDevC, 0.3)
        XCTAssertEqual(luteal.recovery, expectedRecovery(daily, baselines: baselines, skinDev: 0))
        XCTAssertGreaterThan(try XCTUnwrap(luteal.recovery), try XCTUnwrap(plain.recovery))
    }

    func testPass2MissingOrUnusableSkinBaselineClearsStaleDeviation() {
        let daily = recoveryDailyFixture().with(recovery: 99, skinTempDevC: 9, skinTempC: 36)
        let usable = recoveryBaseline(34.5, spread: 0.4)
        let cases: [(Double?, BaselineState?)] = [
            (nil, usable), (34.8, nil),
            (34.8, recoveryBaseline(34.5, spread: 0.4, status: .calibrating)),
            (34.8, recoveryBaseline(34.5, spread: 0.4, status: .stale))
        ]
        for (nightly, skinBaseline) in cases {
            let baselines = AnalyticsEngine.ProfileBaselines(
                hrv: recoveryBaseline(50, spread: 6), skinTemp: skinBaseline)
            let result = IntelligenceEngine.recomputeRecoveryDaily(
                daily, nightlySkinTempC: nightly, baselines: baselines)
            XCTAssertNil(result.skinTempDevC)
            XCTAssertEqual(result.skinTempC, nightly)
            XCTAssertEqual(result.recovery, expectedRecovery(daily, baselines: baselines, skinDev: nil))
        }
    }

    func testPass2SkinTemperatureDoesNotBypassHrvColdStart() {
        let hrvBaselines: [BaselineState?] = [nil, recoveryBaseline(50, spread: 6, status: .calibrating)]
        for hrv in hrvBaselines {
            let result = IntelligenceEngine.recomputeRecoveryDaily(
                recoveryDailyFixture(), nightlySkinTempC: 34.8,
                baselines: AnalyticsEngine.ProfileBaselines(
                    hrv: hrv, skinTemp: recoveryBaseline(34.5, spread: 0.4)))
            XCTAssertNil(result.recovery)
            XCTAssertEqual(result.skinTempDevC, 0.3)
        }
    }

    private func recoveryBaseline(_ mean: Double, spread: Double,
                                  status: BaselineStatus = .trusted) -> BaselineState {
        BaselineState(baseline: mean, spread: spread,
                      nValid: status == .calibrating ? 3 : 14, nightsSinceUpdate: status == .stale ? 15 : 0,
                      status: status)
    }

    private func recoveryDailyFixture() -> DailyMetric {
        DailyMetric(day: "2026-09-09", totalSleepMin: 420, efficiency: 0.85,
                    deepMin: 80, remMin: 90, lightMin: 250, disturbances: 2,
                    restingHr: 58, avgHrv: 48, recovery: 99, strain: 61, exerciseCount: 2,
                    spo2Pct: 97, skinTempDevC: nil, respRateBpm: 15, steps: 42, activeKcalEst: 1_840,
                    spo2Red: 100, spo2Ir: 200, avgSdnn: 44, skinTempC: nil, sleepHrOnly: true)
    }

    private func expectedRecovery(_ daily: DailyMetric, baselines: AnalyticsEngine.ProfileBaselines,
                                  skinDev: Double?) -> Double? {
        RecoveryScorer.recovery(
            hrv: 48, rhr: 58, resp: 15, hrvBaseline: baselines.hrv!, rhrBaseline: nil,
            respBaseline: nil,
            sleepPerf: AnalyticsEngine.Rest.shownComposite(daily: daily).map { $0 / 100.0 } ?? daily.efficiency,
            skinTempDev: skinDev)
    }
}

/// A made-up installed strain model.
private struct MadeUpModel: StrainModel {
    var identity = "made-up"
    var day: @Sendable ([HRSample], Double?) -> Double? = { hr, _ in hr.isEmpty ? nil : 10 }
    func dayStrain21(_ hr: [HRSample], restingHR: Double, hrMax: Double, endTimestamp: Double?) -> Double? {
        day(hr, endTimestamp)
    }
    func targetBand21(recovery: Double) -> ClosedRange<Double>? { nil }
}
