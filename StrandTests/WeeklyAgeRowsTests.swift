import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// A changed date of birth recomputes the saved weekly age rows once, and nothing else.
@MainActor
final class WeeklyAgeRowsTests: XCTestCase {
    private let source = "my-whoop"
    private var computedId: String { source + "-noop" }
    private let weeklyKeys = ["fitness_age", "vo2max_est", "body_age", "vitality"]
    private let sentinel = 999.0

    private func withPreferences(_ body: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let keys = ["profile.dateOfBirth", "profile.age", "profile.sex", "profile.weightKg",
                    "profile.heightCm", "profile.waistCm"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        let marks = IntelligenceEngine.marks
        let savedState = marks.object(forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey)
        RescoreBackgroundScheduler.foregroundForTesting = true
        defer {
            RescoreBackgroundScheduler.foregroundForTesting = false
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            if let savedState { marks.set(savedState, forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey) }
            else { marks.removeObject(forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey) }
        }
        for key in keys { defaults.removeObject(forKey: key) }
        marks.removeObject(forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey)
        defaults.set("male", forKey: "profile.sex")
        defaults.set(80.0, forKey: "profile.weightKg")
        defaults.set(180.0, forKey: "profile.heightCm")
        try await body()
    }

    private func birth(_ year: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: 6, day: 15, hour: 12))!
    }

    /// A finished week three weeks back, its seven days, a stored night and sentinel weekly rows.
    private func seed(_ store: WhoopStore) async throws -> (saturday: String, night: CachedSleepSession) {
        let tz = TimeZone.current.secondsFromGMT()
        let now = Int(Date().timeIntervalSince1970)
        let saturday = IntelligenceEngine.saturdayKey(onOrBefore: AnalyticsEngine.dayString(now - 21 * 86_400, offsetSec: tz))
        let days = (0..<7).compactMap { CorrelationEngine.shiftDay(saturday, by: $0) }
        _ = try await store.upsertDailyMetrics(days.enumerated().map { i, day in
            DailyMetric(day: day, totalSleepMin: 440 + Double(i * 5), efficiency: 0.9, deepMin: 90, remMin: 100,
                        lightMin: 250, disturbances: 2, restingHr: 54 + i % 3, avgHrv: 58 + Double(i),
                        recovery: 70, strain: 45, exerciseCount: 1, steps: 9_000, activeKcalEst: 2_500)
        }, deviceId: computedId)
        let start = IntelligenceEngine.midnightLocal(now, offsetSec: tz) - 20 * 86_400 - 2 * 3_600
        let night = CachedSleepSession(startTs: start, endTs: start + 8 * 3_600, efficiency: 0.9,
                                       restingHr: 54, avgHrv: 60, stagesJSON: "[]")
        _ = try await store.upsertSleepSessions([night], deviceId: computedId)
        // The night's sleep score, stored as its own series.
        _ = try await store.upsertMetricSeries([MetricPoint(day: days[2], key: "sleep_performance", value: 81)],
                                               deviceId: computedId)
        try await writeSentinels(store, saturday: saturday)
        return (saturday, night)
    }

    private func writeSentinels(_ store: WhoopStore, saturday: String) async throws {
        _ = try await store.upsertMetricSeries(weeklyKeys.map { MetricPoint(day: saturday, key: $0, value: sentinel) },
                                               deviceId: computedId)
    }

    private func weekly(_ store: WhoopStore, _ saturday: String) async throws -> [String: Double] {
        var out: [String: Double] = [:]
        for key in weeklyKeys {
            out[key] = try await store.metricSeries(deviceId: computedId, key: key, from: saturday, to: saturday).first?.value
        }
        return out
    }

    private func makeEngine(_ store: WhoopStore, profile: ProfileStore) -> IntelligenceEngine {
        let repo = Repository(deviceId: source)
        repo.setStoreForTesting(store)
        return IntelligenceEngine(repo: repo, profile: profile, deviceId: source)
    }

    private func storeState(_ date: Date) {
        IntelligenceEngine.marks.set(IntelligenceEngine.weeklyAgeRowsState(dateOfBirth: date),
                                     forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey)
    }

    func testMissingStateStoresTheDateAndRewritesNothing() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let (saturday, _) = try await seed(store)
            let profile = ProfileStore()
            let engine = makeEngine(store, profile: profile)
            profile.dateOfBirth = birth(1990)
            let stored = await engine.runWeeklyAgeRowsIfNeeded()
            XCTAssertTrue(stored)
            let rows = try await weekly(store, saturday)
            for key in weeklyKeys { XCTAssertEqual(rows[key], sentinel, "\(key) must not be rewritten") }
            XCTAssertEqual(IntelligenceEngine.marks.string(forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey),
                           IntelligenceEngine.weeklyAgeRowsState(dateOfBirth: birth(1990)))
        }
    }

    func testSameDateOfBirthRewritesNothing() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let (saturday, _) = try await seed(store)
            let profile = ProfileStore()
            let engine = makeEngine(store, profile: profile)
            profile.dateOfBirth = birth(1990)
            storeState(birth(1990))
            await engine.runWeeklyAgeRowsIfNeeded()
            let rows = try await weekly(store, saturday)
            for key in weeklyKeys { XCTAssertEqual(rows[key], sentinel) }
        }
    }

    func testChangedDateOfBirthMovesTheWeeklyRowsAndNothingElse() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let (saturday, night) = try await seed(store)
            let profile = ProfileStore()
            let engine = makeEngine(store, profile: profile)
            profile.dateOfBirth = birth(1990)
            storeState(birth(1990))
            // The 1990 figures, for comparison.
            await engine.runWeeklyAgeRowsIfNeeded(force: true)
            let younger = try await weekly(store, saturday)
            let dailiesBefore = try await store.dailyMetrics(deviceId: computedId, from: "0000-01-01", to: "9999-12-31")
            profile.dateOfBirth = birth(1980)
            let stored = await engine.runWeeklyAgeRowsIfNeeded()
            XCTAssertTrue(stored)
            let older = try await weekly(store, saturday)
            XCTAssertGreaterThan(try XCTUnwrap(older["fitness_age"]), try XCTUnwrap(younger["fitness_age"]))
            XCTAssertGreaterThan(try XCTUnwrap(older["body_age"]), try XCTUnwrap(younger["body_age"]))
            XCTAssertNotEqual(older["vitality"], younger["vitality"])
            XCTAssertNotEqual(older["vo2max_est"], younger["vo2max_est"])
            XCTAssertEqual(IntelligenceEngine.marks.string(forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey),
                           IntelligenceEngine.weeklyAgeRowsState(dateOfBirth: birth(1980)))
            // Day scores (calories, Effort, recovery, sleep), the night and its sleep score stay as they were.
            let dailiesAfter = try await store.dailyMetrics(deviceId: computedId, from: "0000-01-01", to: "9999-12-31")
            XCTAssertEqual(dailiesAfter, dailiesBefore)
            let nights = try await store.sleepSessions(deviceId: computedId, from: night.startTs - 3_600,
                                                       to: night.endTs + 3_600, limit: 10)
            XCTAssertEqual(nights.count, 1)
            XCTAssertEqual(nights.first?.startTs, night.startTs)
            XCTAssertEqual(nights.first?.endTs, night.endTs)
            let score = try await store.metricSeries(deviceId: computedId, key: "sleep_performance",
                                                     from: "0000-01-01", to: "9999-12-31")
            XCTAssertEqual(score.map(\.value), [81])
            // Done once: sentinels written after the run stay.
            try await writeSentinels(store, saturday: saturday)
            await engine.runWeeklyAgeRowsIfNeeded()
            let again = try await weekly(store, saturday)
            for key in weeklyKeys { XCTAssertEqual(again[key], sentinel, "\(key) must not be rewritten twice") }
        }
    }

    func testForcedRunRewritesOnceWithAnUnchangedDate() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let (saturday, _) = try await seed(store)
            let profile = ProfileStore()
            let engine = makeEngine(store, profile: profile)
            profile.dateOfBirth = birth(1990)
            storeState(birth(1990))
            let stored = await engine.runWeeklyAgeRowsIfNeeded(force: true)
            XCTAssertTrue(stored)
            let rows = try await weekly(store, saturday)
            for key in weeklyKeys { XCTAssertNotEqual(rows[key], sentinel, "\(key) must be recomputed") }
            // Without the flag the next check leaves the rows alone.
            try await writeSentinels(store, saturday: saturday)
            await engine.runWeeklyAgeRowsIfNeeded()
            let again = try await weekly(store, saturday)
            for key in weeklyKeys { XCTAssertEqual(again[key], sentinel) }
        }
    }

    /// Rows saved with whole-year ages (a state without the exact-age mark) are rewritten once with the exact age.
    func testRowsSavedWithWholeYearsAreRewrittenOnce() async throws {
        try await withPreferences {
            let store = try await WhoopStore.inMemory()
            let (saturday, _) = try await seed(store)
            let profile = ProfileStore()
            let engine = makeEngine(store, profile: profile)
            profile.dateOfBirth = birth(1990)
            IntelligenceEngine.marks.set(BirthDateHistory.stateKey(dateOfBirth: birth(1990)),
                                         forKey: IntelligenceEngine.weeklyAgeRowsBirthDateKey)
            let stored = await engine.runWeeklyAgeRowsIfNeeded()
            XCTAssertTrue(stored)
            let rows = try await weekly(store, saturday)
            XCTAssertNotEqual(rows["body_age"], sentinel, "body age is recomputed with the exact age")
            try await writeSentinels(store, saturday: saturday)
            await engine.runWeeklyAgeRowsIfNeeded()
            let again = try await weekly(store, saturday)
            XCTAssertEqual(again["body_age"], sentinel, "only once")
        }
    }

    /// The weekly Body Age inputs carry the exact age, not whole years.
    func testWeeklyInputsUseTheExactAge() {
        let inputs = IntelligenceEngine.weeklyVitalityInputs(days: [], age: 34.92, sex: "male", sessions: [])
        XCTAssertEqual(inputs.chronoAge, 34.92, accuracy: 1e-9)
        XCTAssertEqual(inputs.rmssdNorm ?? 0, VitalityEngine.rmssdNorm(forAge: 34.92), accuracy: 1e-9)
    }
}
