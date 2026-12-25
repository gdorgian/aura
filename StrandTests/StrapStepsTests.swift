import XCTest
import StrandAnalytics
import WhoopProtocol
import WhoopStore
@testable import NOOP_Staging

@MainActor
final class StrapStepsTests: XCTestCase {
    private var kept: Data?

    override func setUp() async throws {
        kept = UserDefaults.standard.data(forKey: StrapSteps.key)
        UserDefaults.standard.removeObject(forKey: StrapSteps.key)
    }

    override func tearDown() async throws { UserDefaults.standard.set(kept, forKey: StrapSteps.key) }

    private func strap(_ id: String, model: String) -> PairedDevice {
        PairedDevice(id: id, brand: "WHOOP", model: model, nickname: nil, peripheralId: nil, sourceKind: .liveBLE,
                     capabilities: [], status: .active, addedAt: 0, lastSeenAt: 0)
    }

    func testCountedDaysKeepTheOldCountAndTheNewOneStartsTomorrow() async throws {
        StrapSteps.update("a") { $0.place(.wrist, now: 1) }
        let plans = await StrapSteps.settledPlans(devices: [strap("a", model: "5.0 MG"), strap("b", model: "4.0")],
                                                  manual: 0.8, store: try await WhoopStore.inMemory()) { true }
        let keys = StrapSteps.dayKeys()
        XCTAssertNil(plans["b"], "a 4.0 has no counter")
        XCTAssertEqual(plans["a"]?.recipe(for: keys.today)?.rule, .counter)
        XCTAssertEqual(plans["a"]?.recipe(for: keys.tomorrow)?.rule, .walks)
        XCTAssertEqual(plans["a"]?.recipe(for: keys.tomorrow)?.ticksPerStep, 0.8)
    }

    func testWithNoPlacementAndNoPhoneDataTheCountStays() async throws {
        let plans = await StrapSteps.settledPlans(devices: [strap("a", model: "5.0 MG")], manual: 1, store: try await WhoopStore.inMemory()) { true }
        XCTAssertEqual(plans["a"]?.recipe(for: StrapSteps.dayKeys().tomorrow)?.rule, .counter)
    }

    /// A row with no model label is told by what the strap has sent.
    func testAnUnlabelledStrapCountsOnlyOnceItSentStepSamples() async throws {
        let store = try await WhoopStore.inMemory()
        let row = strap("my-whoop", model: "WHOOP")
        var counts = await StrapSteps.counts(row, store: store)
        XCTAssertFalse(counts)
        _ = try await store.insert(Streams(steps: [StepSample(ts: 100, counter: 1, activityClass: 0)]), deviceId: "my-whoop")
        counts = await StrapSteps.counts(row, store: store)
        XCTAssertTrue(counts)
        let four = await StrapSteps.counts(strap("my-whoop", model: "WHOOP 4.0"), store: store)
        XCTAssertFalse(four)
    }

    func testTheOwnCorrectionSaysWhatItDoes() {
        XCTAssertNil(StrapSteps.ownCorrection(1))
        XCTAssertEqual(StrapSteps.ownPercent(0.8), 25)
        XCTAssertEqual(StrapSteps.ownPercent(1.25), -20)
    }

    func testAChoiceMovesOnlyTomorrow() async throws {
        StrapSteps.update("a") { $0.place(.wrist, now: 1) }
        _ = await StrapSteps.settledPlans(devices: [strap("a", model: "5.0 MG")], manual: 1, store: try await WhoopStore.inMemory()) { false }
        let chosen = StrapSteps.choose("a", manual: 1) { $0.place(.arm, now: 100) }
        let keys = StrapSteps.dayKeys()
        XCTAssertEqual(chosen.plan.recipe(for: keys.today)?.rule, .walks)
        XCTAssertEqual(chosen.plan.recipe(for: keys.tomorrow)?.rule, .counter)
    }

    func testMergedRowsKeepTheAnswerAndTheKeptRowsDays() {
        StrapSteps.update("my-whoop") { $0.plan.settle(StepRecipe(ticksPerStep: 0.8), today: "2026-12-22", tomorrow: "2026-12-23", before: nil) }
        StrapSteps.update("whoop-new") { $0.place(.arm, now: 100) }
        StrapSteps.merge("my-whoop", into: "whoop-new", kept: "my-whoop")
        XCTAssertEqual(StrapSteps.all().count, 1)
        XCTAssertEqual(StrapSteps.settings("my-whoop").placement, .arm)
        XCTAssertEqual(StrapSteps.settings("my-whoop").plan.recipe(for: "2026-12-22")?.ticksPerStep, 0.8)
    }

    /// A recount rewrites complete past days only, and leaves the rest of the row alone.
    func testRecountRewritesOnlyDaysTheRecordingsStillExplain() async throws {
        UserDefaults.standard.set("midnight", forKey: DayCycleMode.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: DayCycleMode.storageKey) }
        let store = try await WhoopStore.inMemory()
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        try registry.setActive("my-whoop")
        let cal = Calendar.current
        let days = (1...2).map { cal.date(byAdding: .day, value: -$0, to: cal.startOfDay(for: Date()))! }
        for day in days {
            // Ten scattered bursts of ten steps, then one walk of 200.
            var counter = 0
            var samples: [StepSample] = []
            let noon = Int(day.timeIntervalSince1970) + 43_200
            for second in 0 ..< 1_500 {
                let moving = second < 1_000 ? second % 100 < 10 : second < 1_200
                if moving { counter += 1 }
                samples.append(StepSample(ts: noon + second, counter: counter, activityClass: moving ? 1 : 0))
            }
            _ = try await store.insert(Streams(steps: samples), deviceId: "my-whoop")
        }
        func row(_ day: Date, _ steps: Int) -> DailyMetric {
            DailyMetric(day: Repository.localDayKey(day), totalSleepMin: 400, efficiency: nil, deepMin: nil, remMin: nil,
                        lightMin: nil, disturbances: nil, restingHr: 50, avgHrv: nil, recovery: nil, strain: nil,
                        exerciseCount: nil, spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil, steps: steps, activeKcalEst: nil)
        }
        // The older day's number is far above what its recordings give, so they are no longer complete.
        _ = try await store.upsertDailyMetrics([row(days[0], 300), row(days[1], 9_000)], deviceId: "my-whoop-noop")
        let keys = StrapSteps.dayKeys()
        StrapSteps.update("my-whoop") { $0.place(.wrist, now: 1); $0.plan.settle(StepRecipe(rule: .walks), today: keys.today, tomorrow: keys.tomorrow, before: StepRecipe()) }

        let done = await StrapSteps.recount(strap: "my-whoop", manual: 1, store: store, noFootfall: []) { _, _ in }

        XCTAssertEqual(done, 1)
        let after = try await store.dailyMetrics(deviceId: "my-whoop-noop", from: "0000-01-01", to: "9999-12-31")
        XCTAssertEqual(after.last?.steps ?? 0, 200, accuracy: 2)
        XCTAssertEqual(after.last?.restingHr, 50)
        XCTAssertEqual(after.first?.steps, 9_000)
        XCTAssertEqual(StrapSteps.settings("my-whoop").plan.recipe(for: Repository.localDayKey(days[1]))?.rule, .counter)
    }
}
