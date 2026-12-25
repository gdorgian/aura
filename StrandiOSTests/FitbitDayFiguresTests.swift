import XCTest
import WhoopStore
import WhoopProtocol
import StrandAnalytics
@testable import NOOP_Staging

/// Step 3 of the Fitbit work: a day's steps, calories and Effort come from the device worn
/// longest, and the Fitbit's heart rate fills the minutes the strap missed on the charts and in detection.
@MainActor
final class FitbitDayFiguresTests: XCTestCase {
    private let day = "2026-11-24"

    private func row(steps: Int?, kcal: Double?, strain: Double?, sleep: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: strain, exerciseCount: nil,
                    steps: steps, activeKcalEst: kcal)
    }

    private var strap: [DailyMetric] { [row(steps: 900, kcal: 700, strain: 3, sleep: 440)] }
    private var fitbit: [DailyMetric] { [row(steps: 11_000, kcal: 520, strain: 12)] }

    private func owners(strapWorn: Double?, fitbitWorn: Double?, order: [String] = SourceOrder.defaultOrder) -> [String: String] {
        var worn: [String: [String: Double]] = [:]
        if let strapWorn { worn[SourceOrder.strap] = [day: strapWorn] }
        if let fitbitWorn { worn[SourceOrder.fitbit] = [day: fitbitWorn] }
        return Repository.dayOwners(strap: strap, imports: [(SourceOrder.fitbit, fitbit)], order: order, worn: worn)
    }

    func testTheDeviceWornLongestGivesTheDayFigures() throws {
        let owners = owners(strapWorn: 8 * 3600, fitbitWorn: 16 * 3600)
        XCTAssertEqual(owners[day], SourceOrder.fitbit)
        let merged = try XCTUnwrap(Repository.mergeBySourceOrder(
            strap: strap, imports: [(SourceOrder.fitbit, fitbit)], nights: SourceOrder.defaultOrder,
            spo2: SourceOrder.defaultOrder, breathing: SourceOrder.defaultOrder, dayOwners: owners).first)
        XCTAssertEqual(merged.steps, 11_000)
        XCTAssertEqual(merged.activeKcalEst, 520)
        XCTAssertEqual(merged.strain, 12)
        XCTAssertEqual(merged.totalSleepMin, 440, "the night stays with the Nights order")
        XCTAssertEqual(Repository.activeKcalDays(strap: strap, merged: [merged], imports: [(SourceOrder.fitbit, fitbit)],
                                                 dayOwners: owners), [day],
                       "the Fitbit's calories are its active energy, not a strap total")
    }

    func testADayWornOnBothFollowsTheOrder() {
        XCTAssertEqual(owners(strapWorn: 23 * 3600, fitbitWorn: 23.8 * 3600)[day], SourceOrder.strap,
                       "under an hour longer: the order decides")
        let fitbitFirst = SourceOrder.normalized([SourceOrder.fitbit, SourceOrder.strap])
        XCTAssertEqual(owners(strapWorn: 23.8 * 3600, fitbitWorn: 23 * 3600, order: fitbitFirst)[day], SourceOrder.fitbit)
        XCTAssertEqual(owners(strapWorn: 20 * 3600, fitbitWorn: 6 * 3600, order: fitbitFirst)[day], SourceOrder.strap,
                       "the strap worn far longer takes the day back")
    }

    func testAnUnknownWornTimeKeepsTheOldRule() throws {
        XCTAssertEqual(owners(strapWorn: nil, fitbitWorn: 16 * 3600)[day], SourceOrder.strap)
        XCTAssertEqual(owners(strapWorn: 8 * 3600, fitbitWorn: nil)[day], SourceOrder.strap)
        let merged = try XCTUnwrap(Repository.mergeBySourceOrder(
            strap: strap, imports: [(SourceOrder.fitbit, fitbit)], nights: SourceOrder.defaultOrder,
            spo2: SourceOrder.defaultOrder, breathing: SourceOrder.defaultOrder,
            dayOwners: owners(strapWorn: nil, fitbitWorn: 16 * 3600)).first)
        XCTAssertEqual(merged.steps, 900)
        XCTAssertEqual(Repository.activeKcalDays(strap: strap, merged: [merged], imports: [(SourceOrder.fitbit, fitbit)],
                                                 dayOwners: [day: SourceOrder.strap]), [])
    }

    func testAFitbitOnlyDayIsTheFitbits() {
        let owners = Repository.dayOwners(strap: [], imports: [(SourceOrder.fitbit, fitbit)],
                                          order: SourceOrder.defaultOrder, worn: [:])
        XCTAssertEqual(owners[day], SourceOrder.fitbit)
    }

    func testAFigureTheOwnerLacksComesFromTheOther() throws {
        let partial = [row(steps: nil, kcal: nil, strain: 12)]
        let merged = try XCTUnwrap(Repository.mergeBySourceOrder(
            strap: strap, imports: [(SourceOrder.fitbit, partial)], nights: SourceOrder.defaultOrder,
            spo2: SourceOrder.defaultOrder, breathing: SourceOrder.defaultOrder, dayOwners: [day: SourceOrder.fitbit]).first)
        XCTAssertEqual(merged.strain, 12)
        XCTAssertEqual(merged.steps, 900)
        XCTAssertEqual(merged.activeKcalEst, 700)
    }

    /// End to end: Today and the steps and Effort history take the day from the Fitbit worn by day.
    func testTodayAndTheHistoryShowTheFitbitsDay() async throws {
        try await checkDay(rule: nil, steps: 11_000, strain: 12)
    }

    /// Settings › Sources › Your day › Your order: the order alone decides, whatever was worn longest.
    func testYourOrderKeepsTheStrapsDay() async throws {
        try await checkDay(rule: SourceOrder.DayFigures.order.rawValue, steps: 900, strain: 3)
    }

    private func checkDay(rule: String?, steps expectedSteps: Int, strain expectedStrain: Double) async throws {
        let store = try await WhoopStore.inMemory()
        let day = Repository.localDayKey(Date().addingTimeInterval(-86_400))
        let strapRow = DailyMetric(day: day, totalSleepMin: 440, efficiency: 0.9, deepMin: 80, remMin: 90, lightMin: 270,
                                   disturbances: nil, restingHr: 55, avgHrv: 60, recovery: 70, strain: 3, exerciseCount: nil,
                                   steps: 900, activeKcalEst: 700)
        let fitbitRow = DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                    disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: 12, exerciseCount: nil,
                                    steps: 11_000, activeKcalEst: 520)
        _ = try await store.upsertDailyMetrics([strapRow], deviceId: "my-whoop")
        _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: DayEnergy.dayWornSecondsKey, value: 8 * 3600)],
                                               deviceId: "my-whoop-noop")
        _ = try await store.upsertDailyMetrics([fitbitRow], deviceId: "fitbit-health")
        _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: DayEnergy.dayWornSecondsKey, value: 16 * 3600)],
                                               deviceId: "fitbit-health")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let saved = ["noop.sources.order", StepsSource.key, SourceOrder.dayFiguresKey]
            .map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.removeObject(forKey: "noop.sources.order")
        UserDefaults.standard.removeObject(forKey: StepsSource.key)
        UserDefaults.standard.set(rule, forKey: SourceOrder.dayFiguresKey)

        await repo.refresh()
        let today = try XCTUnwrap(repo.days.first { $0.day == day })
        XCTAssertEqual(today.steps, expectedSteps)
        XCTAssertEqual(today.strain, expectedStrain)
        XCTAssertEqual(today.totalSleepMin, 440)
        XCTAssertEqual(repo.activeKcalDays.contains(day), expectedSteps == 11_000)
        let steps = await repo.resolvedSeries(key: "steps", source: "my-whoop", days: 5)
        XCTAssertEqual(steps.points.first { $0.day == day }?.value, Double(expectedSteps), "the steps history")
        let effort = await repo.resolvedSeries(key: "strain", source: "my-whoop", days: 5)
        XCTAssertEqual(effort.points.first { $0.day == day }?.value, expectedStrain, "the Effort history")
    }

    // MARK: Heart rate

    func testTheFitbitFillsOnlyTheMinutesTheStrapMissed() {
        let t0 = 1_790_000_040 / 60 * 60
        let strap = (0..<120).map { HRSample(ts: t0 + $0, bpm: 60) }
        let fitbit = (0..<5).map { HRSample(ts: t0 + $0 * 60, bpm: 90) }
        let worn = Repository.fillingMinutes(strap, with: fitbit)
        XCTAssertEqual(worn.count, 123, "two strap minutes kept whole, three Fitbit minutes added")
        XCTAssertEqual(worn.filter { $0.bpm == 90 }.map(\.ts), [t0 + 120, t0 + 180, t0 + 240])
        XCTAssertEqual(Repository.fillingMinutes(strap, with: []), strap)
    }

    func testOnlyAnAppSessionReadsTheFitbit() {
        XCTAssertEqual(Repository.workoutHrReadIds(source: "my-whoop-noop", activeStrapId: "my-whoop", importedIds: ["my-whoop"]),
                       ["my-whoop", "fitbit-health"])
        XCTAssertEqual(Repository.workoutHrReadIds(source: "manual", activeStrapId: "my-whoop", importedIds: ["my-whoop"]),
                       ["my-whoop", "fitbit-health"])
        XCTAssertEqual(Repository.workoutHrReadIds(source: "apple-health", activeStrapId: "my-whoop", importedIds: ["my-whoop"]),
                       ["my-whoop"], "an imported session keeps its own reads")
        XCTAssertEqual(Repository.workoutHrReadIds(source: "fitbit-health", activeStrapId: "my-whoop", importedIds: ["my-whoop"]),
                       ["my-whoop", "fitbit-health"], "the Fitbit's own session reads its heart rate")
    }

    func testAStoredFitbitWorkoutReadsItsHeartRate() async throws {
        let store = try await WhoopStore.inMemory()
        let t0 = 1_790_000_000 / 60 * 60
        _ = try await store.insert(Streams(hr: (0..<30).map { HRSample(ts: t0 + $0 * 60, bpm: 150) }), deviceId: "fitbit-health")
        let repo = Repository(deviceId: "test-fitbit-hr-\(UUID().uuidString)")
        repo.setStoreForTesting(store)
        let samples = await repo.hrSamples(deviceIds: [repo.deviceId, "fitbit-health"], from: t0, to: t0 + 1800)
        XCTAssertEqual(samples.count, 30)
        let worn = await repo.wornHrSamples(from: t0, to: t0 + 1800)
        XCTAssertEqual(worn.count, 30)
    }

    /// Year in Sport's hardest-session curve reads `wornHrSamples`: a Fitbit-only session draws the Fitbit's
    /// heart rate, and a strap session draws exactly the strap's.
    func testYearInSportHardestCurveReadsTheWornHeartRate() async throws {
        let t0 = 1_790_000_000 / 60 * 60
        let fitbitStore = try await WhoopStore.inMemory()
        _ = try await fitbitStore.insert(Streams(hr: (0..<30).map { HRSample(ts: t0 + $0 * 60, bpm: 150) }),
                                         deviceId: "fitbit-health")
        let fitbitOnly = Repository(deviceId: "test-fitbit-only-\(UUID().uuidString)")
        fitbitOnly.setStoreForTesting(fitbitStore)
        let fitbitCurve = await fitbitOnly.wornHrSamples(from: t0, to: t0 + 1800, limit: 6000)
        XCTAssertEqual(fitbitCurve.map(\.bpm), Array(repeating: 150, count: 30))

        let strapStore = try await WhoopStore.inMemory()
        let strapId = "test-strap-\(UUID().uuidString)"
        _ = try await strapStore.insert(Streams(hr: (0..<1800).map { HRSample(ts: t0 + $0, bpm: 120) }), deviceId: strapId)
        let strap = Repository(deviceId: strapId)
        strap.setStoreForTesting(strapStore)
        let strapCurve = await strap.wornHrSamples(from: t0, to: t0 + 1800, limit: 6000)
        let strapOnly = await strap.hrSamples(from: t0, to: t0 + 1800, limit: 6000)
        XCTAssertEqual(strapCurve.map(\.ts), strapOnly.map(\.ts), "a strap session's curve is unchanged")
        XCTAssertEqual(strapCurve.map(\.bpm), strapOnly.map(\.bpm))
        XCTAssertEqual(strapCurve.count, 1800)
    }
}
