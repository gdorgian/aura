import XCTest
import WhoopProtocol
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// One Fitbit, one baseline: its Google, Apple Health and export rows are one device's days,
/// scored with the strap's whole Charge formula.
final class FitbitBaselineTests: XCTestCase {
    private func night(_ day: String, hrv: Double?, rhr: Int?, sleep: Double?, resp: Double? = 14) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: sleep.map { _ in 0.92 }, deepMin: sleep.map { _ in 70 },
                    remMin: sleep.map { _ in 90 }, lightMin: sleep.map { $0 - 160 }, disturbances: nil, restingHr: rhr,
                    avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil,
                    respRateBpm: resp)
    }

    func testTheFitbitIsOneDeviceAndItsBestSourceLeads() {
        XCTAssertEqual(Repository.wearableDevices.first, ["fitbit-health", "google-health-import", "fitbit-import"])
        XCTAssertTrue(Repository.wearableDevices.contains(["oura-import"]), "every other source is its own device")
        XCTAssertEqual(Repository.wearableDevices.flatMap { $0 }.sorted(), Repository.wearableImportSources.sorted())

        let google = night("2026-11-20", hrv: nil, rhr: 55, sleep: 400)
        let export = night("2026-11-20", hrv: 41, rhr: 56, sleep: 390)
        let older = night("2026-11-19", hrv: 39, rhr: 57, sleep: 380)
        let days = Repository.deviceDays(Repository.wearableDevices[0],
                                         ["fitbit-health": ["2026-11-20": google],
                                          "fitbit-import": ["2026-11-20": export, "2026-11-19": older]])
        XCTAssertEqual(days.map(\.day), ["2026-11-19", "2026-11-20"])
        XCTAssertEqual(days[1].totalSleepMin, 400, "the best source's night leads")
        XCTAssertEqual(days[1].restingHr, 55)
        XCTAssertEqual(days[1].avgHrv, 41, "a gap is filled from the export")
        XCTAssertEqual(days[0], older)
    }

    // MARK: - One Fitbit on the Sources page

    /// An order saved while the Fitbit's sources were apart keeps one Fitbit, where its first source was.
    func testASavedOrderKeepsOneFitbitWhereItsFirstSourceWas() {
        let order = SourceOrder.normalized(["fitbit-import", "strap", "fitbit-health", "oura-import"])
        XCTAssertEqual(Array(order.prefix(3)), [SourceOrder.fitbit, "strap", "oura-import"])
        XCTAssertEqual(order.filter { $0 == SourceOrder.fitbit }.count, 1)
        XCTAssertTrue(order.allSatisfy { !Repository.fitbitSources.contains($0) })
        XCTAssertEqual(Array(SourceOrder.defaultOrder.prefix(2)), ["strap", SourceOrder.fitbit])
        XCTAssertTrue(SourceOrder.defaultOrder.allSatisfy { !Repository.fitbitSources.contains($0) })
    }

    /// The merge reads the Fitbit as one device: a day from its best source with the gaps filled, a night once.
    func testTheMergeReadsTheFitbitAsOneDevice() throws {
        let google = night("2026-11-20", hrv: nil, rhr: 55, sleep: 400)
        let export = night("2026-11-20", hrv: 41, rhr: 56, sleep: 390)
        let oura = night("2026-11-20", hrv: 50, rhr: 50, sleep: 420)
        let days = Repository.wearableDeviceDays([("google-health-import", []), ("fitbit-import", [export]),
                                                  ("fitbit-health", [google]), ("oura-import", [oura])])
        XCTAssertEqual(days.map(\.0), [SourceOrder.fitbit, "oura-import"])
        let fitbitDay = try XCTUnwrap(days.first?.1.first)
        XCTAssertEqual(fitbitDay.totalSleepMin, 400, "the live read leads")
        XCTAssertEqual(fitbitDay.avgHrv, 41, "the export fills its gap")

        let wake = 1_795_996_800 + 30_000
        func session(_ end: Int) -> CachedSleepSession {
            CachedSleepSession(startTs: end - 25_000, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        }
        let fromGoogle = Repository.stamped([session(wake)], deviceId: "fitbit-health")
        let fromExport = Repository.stamped([session(wake - 300), session(wake - 86_400)], deviceId: "fitbit-import")
        let nights = Repository.wearableDeviceSleeps([("fitbit-import", fromExport), ("fitbit-health", fromGoogle)])
        XCTAssertEqual(nights.map(\.0), [SourceOrder.fitbit])
        XCTAssertEqual(nights.first?.1.map(\.endTs).sorted(), [wake - 86_400, wake], "each night once")
        XCTAssertEqual(nights.first?.1.first { $0.endTs == wake }?.deviceId, "fitbit-health")
    }

    /// A chart reads the Fitbit's sources best first, wherever the Fitbit stands in the order.
    @MainActor
    func testAChartReadsTheFitbitsSourcesBestFirst() {
        let cs = Repository.sourceCandidates(forKey: "hrv", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                             order: SourceOrder.normalized([SourceOrder.fitbit, "strap"]))
        XCTAssertEqual(Array(cs.prefix(3).map(\.source)), Repository.fitbitSources)
        XCTAssertEqual(Repository.sourceCandidates(forKey: "hrv", preferredSource: SourceOrder.fitbit,
                                                   actualWhoopSource: "my-whoop").map(\.source), Repository.fitbitSources)
    }

    /// End to end: a night read from Google and from an export is one Fitbit night everywhere, and the Sources page
    /// lists one Fitbit.
    @MainActor
    func testAFitbitReadTwiceIsOneDeviceEverywhere() async throws {
        let store = try await WhoopStore.inMemory()
        let wake = Calendar.current.startOfDay(for: Date().addingTimeInterval(-86_400)).addingTimeInterval(7 * 3600)
        let day = Repository.localDayKey(wake)
        let onset = Int(wake.timeIntervalSince1970) - 8 * 3600
        _ = try await store.upsertDailyMetrics([night(day, hrv: nil, rhr: 55, sleep: 430)], deviceId: "fitbit-health")
        _ = try await store.upsertDailyMetrics([night(day, hrv: 41, rhr: 56, sleep: 425)], deviceId: "fitbit-import")
        _ = try await store.upsertSleepSessions([CachedSleepSession(startTs: onset, endTs: onset + 8 * 3600, efficiency: 0.9,
                                                                    restingHr: 55, avgHrv: nil, stagesJSON: nil)],
                                                deviceId: "fitbit-health")
        _ = try await store.upsertSleepSessions([CachedSleepSession(startTs: onset + 120, endTs: onset + 8 * 3600 - 60,
                                                                    efficiency: 0.9, restingHr: 56, avgHrv: 41, stagesJSON: nil)],
                                                deviceId: "fitbit-import")
        // Not "my-whoop": the store registers that strap from the start, and a paired strap gets its own row.
        let repo = Repository(deviceId: "test-fitbit-\(UUID().uuidString)")
        repo.setStoreForTesting(store)
        let storedOrders = ["noop.sources.order", "noop.sources.order.nights"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in storedOrders { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.removeObject(forKey: "noop.sources.order")
        SourceOrder.setOverride(nil, for: .nights)

        await repo.refresh()
        let today = try XCTUnwrap(repo.days.first { $0.day == day })
        XCTAssertEqual(today.totalSleepMin, 430, "the live read's night")
        XCTAssertEqual(today.avgHrv, 41, "the export fills its HRV")
        func onDay(_ s: CachedSleepSession) -> Bool { Repository.localDayKey(Repository.wakeDay(s)) == day }
        XCTAssertEqual(repo.sleeps.filter(onDay).map(\.deviceId), ["fitbit-health"], "the Sleep page shows the night once")
        let all = await repo.allSleepSessions(days: 5)
        XCTAssertEqual(all.filter(onDay).map(\.deviceId), ["fitbit-health"], "every night read")
        let devices = await repo.devicesWithData()
        XCTAssertEqual(devices, [SourceOrder.fitbit], "one Fitbit on the Sources page")
        let tiles = await repo.latestMeasureSources()
        XCTAssertEqual(tiles[.nights], SourceOrder.fitbit)
    }

    /// Case 2 (a new user with a Fitbit export): ten nights from the export are the baseline the first nights read
    /// from Google are scored against, so they get a Charge at once instead of calibrating for a week.
    func testAnExportsHistoryGivesTheFitbitsNewNightsACharge() async throws {
        let store = try await WhoopStore.inMemory()
        let exportNights = (3...12).map { night(String(format: "2026-11-%02d", $0), hrv: 45, rhr: 52, sleep: 420) }
        let googleNights = [night("2026-11-13", hrv: 48, rhr: 51, sleep: 430), night("2026-11-14", hrv: 46, rhr: 52, sleep: 410)]
        _ = try await store.upsertDailyMetrics(exportNights, deviceId: "fitbit-import")
        _ = try await store.upsertDailyMetrics(googleNights, deviceId: "fitbit-health")
        XCTAssertTrue(IntelligenceEngine.watchRecoveries(appleRows: googleNights, allTerms: true).allSatisfy { $0.recovery == nil },
                      "two nights alone are still calibrating")

        try await WearableImporter.scoreStoredHistory(store: store, deviceId: "fitbit-health")

        let scored = try await store.dailyMetrics(deviceId: "fitbit-health", from: "2026-11-13", to: "2026-11-14")
        XCTAssertEqual(scored.count, 2)
        XCTAssertTrue(scored.allSatisfy { $0.recovery != nil }, "scored against the export's nights")
    }

    /// The daily pass covers three weeks, but each of its nights is scored against the device's nights before it,
    /// up to 90, so the Fitbit's new nights keep a Charge from an export that ended before the pass's window.
    @MainActor
    func testTheDailyPassScoresNewNightsAgainstOlderNights() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let tz = TimeZone.current.secondsFromGMT()
            let today = IntelligenceEngine.midnightLocal(Int(Date().timeIntervalSince1970), offsetSec: tz)
            func day(_ ago: Int) -> String { AnalyticsEngine.dayString(today - ago * 86400, offsetSec: tz) }
            let exportNights = (22...31).map { night(day($0), hrv: 45, rhr: 52, sleep: 420) }
            let newNights = [night(day(1), hrv: 48, rhr: 51, sleep: 430), night(day(0), hrv: 46, rhr: 52, sleep: 410)]
            _ = try await store.upsertDailyMetrics(exportNights, deviceId: "fitbit-import")
            _ = try await store.upsertDailyMetrics(newNights, deviceId: "fitbit-health")
            let repo = Repository(deviceId: "my-whoop")
            repo.setStoreForTesting(store)
            let engine = IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: "my-whoop")

            await engine.analyzeRecent(maxDays: 21)

            let scored = try await store.dailyMetrics(deviceId: "fitbit-health", from: day(1), to: day(0))
            XCTAssertEqual(scored.count, 2)
            XCTAssertTrue(scored.allSatisfy { $0.recovery != nil }, "scored against the export's nights before the pass")
            let export = try await store.dailyMetrics(deviceId: "fitbit-import", from: day(31), to: day(22))
            XCTAssertTrue(export.allSatisfy { $0.recovery == nil }, "the pass writes only its own days")
        }
    }

    /// End to end for a Fitbit and no strap (Reddit, 23 Dec 2026: 0.0 until a run synced): the daily pass gives a day
    /// without a workout a strain and shows it, adds a run once however often it scores, and leaves a day it read
    /// nothing for empty.
    @MainActor
    func testTheDailyPassScoresAFitbitDayWithoutAWorkout() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let tz = TimeZone.current.secondsFromGMT()
            let today = IntelligenceEngine.midnightLocal(Int(Date().timeIntervalSince1970), offsetSec: tz)
            func start(_ ago: Int) -> Int { today - ago * 86_400 }
            func day(_ ago: Int) -> String { AnalyticsEngine.dayString(start(ago) + 43_200, offsetSec: tz) }
            _ = try await store.upsertDailyMetrics((1...3).map { night(day($0), hrv: 45, rhr: 58, sleep: 420) },
                                                   deviceId: "fitbit-health")
            func minutes(_ ago: Int, run: Bool) -> [HRSample] {
                (120..<1_320).map { m in
                    HRSample(ts: start(ago) + m * 60, bpm: run && (1_080..<1_125).contains(m) ? 150 : m < 420 ? 58 : 82 + m % 9)
                }
            }
            _ = try await store.insert(Streams(hr: minutes(1, run: false) + minutes(2, run: true)), deviceId: "fitbit-health")
            let run = start(2) + 1_080 * 60
            _ = try await store.upsertWorkouts([WorkoutRow(
                startTs: run, endTs: run + 2_700, sport: "Running", source: "apple-health", durationS: 2_700, energyKcal: nil,
                avgHr: 150, maxHr: 150, strain: 50, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil,
                avgHrTyped: nil)], deviceId: "apple-health")
            let repo = Repository(deviceId: "my-whoop")
            repo.setStoreForTesting(store)
            let engine = IntelligenceEngine(repo: repo, profile: ProfileStore(), deviceId: "my-whoop")

            await engine.analyzeRecent(maxDays: 21)
            func strains() async throws -> [String: Double?] {
                Dictionary(uniqueKeysWithValues: try await store.dailyMetrics(deviceId: "fitbit-health", from: day(3), to: day(1))
                    .map { ($0.day, $0.strain) })
            }
            let first = try await strains()
            let quiet = try XCTUnwrap(first[day(1)] ?? nil, "a day without a workout")
            XCTAssertGreaterThan(quiet, 5)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(first[day(2)] ?? nil), 50, "never below its run")
            XCTAssertNil(first[day(3)] ?? nil, "nothing read, no number")
            XCTAssertEqual(repo.days.first { $0.day == day(1) }?.strain, quiet, "shown once the pass ends")

            await engine.analyzeRecent(maxDays: 21)
            let second = try await strains()
            XCTAssertEqual(first, second, "a second pass adds nothing")
        }
    }

    /// The pass reads the profile and writes its watermark to the host app's settings: clear them for the test and
    /// put the app's own back after.
    @MainActor
    private func withPreferences(_ body: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let keys = [
            "profile.dateOfBirth", "profile.age", "profile.sex", "profile.weightKg",
            "profile.heightCm", "profile.waistCm", "profile.hrMaxOverride", "profile.stepTicksPerStep",
            "profile.stepsCalibrationCoefficient", "profile.stepsCalibrationSampleDays",
            "profile.stepsCalibrationConfidence", "profile.stepsCalibrationManual",
            "profile.stepsManualCoefficient", "profile.stepsHasBankedMotion",
            "noop.hrvBaselineEpoch", "noop.recoveryBaselineEpoch", UnitPrefs.hrvWindowKey,
            DayCycleMode.storageKey,
            PuffinExperiment.experimentalSleepV2Key, PuffinExperiment.motionAwareWakeKey,
            PuffinExperiment.banisterEffortKey, MaxHeartRate.measuredLevelKey,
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
        try await body()
    }
}
