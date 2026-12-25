import XCTest
@testable import WhoopStore

final class HealthDayMergeTests: XCTestCase {
    private let device = "apple-health"
    private let all: HealthDayFields = [.steps, .activeKcal, .basalKcal, .vo2max, .avgHr, .maxHr, .weight,
                                        .restingHr, .hrv, .spo2, .respRate, .sleep]

    private func apple(_ day: String, steps: Int? = nil, activeKcal: Double? = nil, basalKcal: Double? = nil,
                       walkingHr: Int? = nil, weightKg: Double? = nil) -> AppleDaily {
        AppleDaily(day: day, steps: steps, activeKcal: activeKcal, basalKcal: basalKcal, vo2max: nil, avgHr: nil,
                   maxHr: nil, walkingHr: walkingHr, weightKg: weightKg)
    }
    private func daily(_ day: String, sleep: Double? = nil, deep: Double? = nil, restingHr: Int? = nil,
                       hrv: Double? = nil, recovery: Double? = nil, steps: Int? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: nil, deepMin: deep, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: restingHr, avgHrv: hrv, recovery: recovery, strain: nil,
                    exerciseCount: nil, steps: steps, avgSdnn: hrv)
    }
    private func rows(_ store: WhoopStore, _ day: String) async throws -> (apple: AppleDaily?, daily: DailyMetric?) {
        let a = try await store.appleDaily(deviceId: device, from: day, to: day)
        let d = try await store.dailyMetrics(deviceId: device, from: day, to: day)
        return (a.first, d.first)
    }

    func testAnOldWeighInLeavesTheRestOfItsDay() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-10-01"
        try await store.mergeHealthDays(apple: [apple(day, steps: 9000, activeKcal: 510, basalKcal: 1700, walkingHr: 96)],
                                        daily: [daily(day, sleep: 430, deep: 80, restingHr: 52, hrv: 61)], deviceId: device)
        // A whole pass that cleared fields in its own window, with a weigh-in from before it.
        try await store.mergeHealthDays(apple: [apple(day, weightKg: 80.5)], daily: [daily(day)],
                                        gone: all, goneFrom: "2026-11-24", deviceId: device)
        let now = try await rows(store, day)
        XCTAssertEqual(now.apple, apple(day, steps: 9000, activeKcal: 510, basalKcal: 1700, walkingHr: 96, weightKg: 80.5))
        XCTAssertEqual(now.daily, daily(day, sleep: 430, deep: 80, restingHr: 52, hrv: 61))
    }

    func testAValueDeletedInHealthGoes() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-20"
        try await store.mergeHealthDays(apple: [apple(day, steps: 9000, activeKcal: 510)],
                                        daily: [daily(day, sleep: 430, deep: 80, restingHr: 52, hrv: 61)], deviceId: device)
        try await store.mergeHealthDays(apple: [apple(day, activeKcal: 510)], daily: [daily(day, restingHr: 52)],
                                        gone: all, goneFrom: "2026-11-24", deviceId: device)
        let now = try await rows(store, day)
        XCTAssertEqual(now.apple, apple(day, activeKcal: 510))
        XCTAssertEqual(now.daily, daily(day, restingHr: 52))
    }

    func testADayWhoseOnlyValueWasDeletedIsCleared() async throws {
        let store = try await WhoopStore.inMemory()
        let days = ["2026-11-20", "2026-12-01", "2026-12-20"]
        try await store.mergeHealthDays(apple: days.map { apple($0, steps: 9000) }, daily: days.map { daily($0, restingHr: 52) },
                                        deviceId: device)
        // Without word of a deletion the day stays. With it, the day goes, and one from before the read stays.
        try await store.mergeHealthDays(apple: [apple(days[2], steps: 9000)], daily: [daily(days[2], restingHr: 52)],
                                        emptyDaysFrom: "2026-11-24", deviceId: device)
        var now = try await rows(store, days[1])
        XCTAssertEqual(now.apple?.steps, 9000)
        try await store.mergeHealthDays(apple: [apple(days[2], steps: 9000)], daily: [daily(days[2], restingHr: 52)],
                                        gone: [.steps], goneFrom: "2026-11-24", emptyDaysFrom: "2026-11-24", deviceId: device)
        now = try await rows(store, days[1])
        XCTAssertNil(now.apple?.steps)
        XCTAssertEqual(now.daily?.restingHr, 52)
        let before = try await rows(store, days[0]), last = try await rows(store, days[2])
        XCTAssertEqual(before.apple?.steps, 9000)
        XCTAssertEqual(last.apple?.steps, 9000)
    }

    func testOnlyTheFieldsKnownToBeGoneAreCleared() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-20"
        try await store.mergeHealthDays(apple: [apple(day, steps: 9000, activeKcal: 510)], daily: [daily(day, sleep: 430)],
                                        deviceId: device)
        try await store.mergeHealthDays(apple: [apple(day)], daily: [daily(day)], gone: [.steps], goneFrom: "2026-11-24",
                                        deviceId: device)
        let now = try await rows(store, day)
        XCTAssertEqual(now.apple, apple(day, activeKcal: 510))
        XCTAssertEqual(now.daily, daily(day, sleep: 430))
    }

    func testACorrectedValueArrives() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-20"
        try await store.mergeHealthDays(apple: [apple(day, steps: 9000)], daily: [daily(day, restingHr: 52)], deviceId: device)
        try await store.mergeHealthDays(apple: [apple(day, steps: 7000)], daily: [daily(day, restingHr: 55)], deviceId: device)
        let now = try await rows(store, day)
        XCTAssertEqual(now.apple?.steps, 7000)
        XCTAssertEqual(now.daily?.restingHr, 55)
    }

    func testRecoveryStaysUntilItsNightChanges() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-12-20"
        try await store.upsertDailyMetrics([daily(day, restingHr: 52, hrv: 61, recovery: 70)], deviceId: device)
        try await store.mergeHealthDays(apple: [], daily: [daily(day, restingHr: 52, hrv: 61)], deviceId: device)
        var now = try await rows(store, day)
        XCTAssertEqual(now.daily?.recovery, 70)
        try await store.mergeHealthDays(apple: [], daily: [daily(day, restingHr: 58, hrv: 61)], deviceId: device)
        now = try await rows(store, day)
        XCTAssertNil(now.daily?.recovery)
    }

    func testStepsFromAFileFollowHealth() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDailyMetrics([daily("2026-12-20", steps: 3000), daily("2026-12-21")], deviceId: device)
        try await store.mergeHealthDays(
            apple: [apple("2026-12-20", steps: 9000), apple("2026-12-21", steps: 4000)],
            daily: [daily("2026-12-20"), daily("2026-12-21")], deviceId: device)
        let first = try await rows(store, "2026-12-20"), second = try await rows(store, "2026-12-21")
        XCTAssertEqual(first.daily?.steps, 9000)
        XCTAssertNil(second.daily?.steps)
    }
}
