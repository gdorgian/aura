import XCTest
@testable import WhoopStore

final class HealthDayRepairTests: XCTestCase {
    private let device = "apple-health"

    private func emptied(_ day: String, weightKg: Double? = 80) -> AppleDaily {
        AppleDaily(day: day, steps: nil, activeKcal: nil, basalKcal: nil, vo2max: nil, avgHr: nil, maxHr: nil,
                   walkingHr: nil, weightKg: weightKg)
    }
    private func daily(_ day: String, sleep: Double? = nil, restingHr: Int? = nil, hrv: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: restingHr, avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil,
                    avgSdnn: hrv)
    }

    func testAnEmptiedDayComesBack() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-10-01"
        try await store.upsertAppleDaily([emptied(day)], deviceId: device)
        try await store.upsertDailyMetrics([daily(day)], deviceId: device)
        try await store.upsertMetricSeries([
            MetricPoint(day: day, key: "steps", value: 9000), MetricPoint(day: day, key: "active_kcal", value: 510),
            MetricPoint(day: day, key: "resting_hr", value: 51.6), MetricPoint(day: day, key: "hrv", value: 61),
            MetricPoint(day: day, key: "asleep_min", value: 430), MetricPoint(day: day, key: "weight", value: 80),
        ], deviceId: device)
        let more = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24")
        XCTAssertFalse(more)
        let apple = try await store.appleDaily(deviceId: device, from: day, to: day)
        XCTAssertEqual(apple, [AppleDaily(day: day, steps: 9000, activeKcal: 510, basalKcal: nil, vo2max: nil, avgHr: nil,
                                          maxHr: nil, walkingHr: nil, weightKg: 80)])
        let rows = try await store.dailyMetrics(deviceId: device, from: day, to: day)
        XCTAssertEqual(rows, [daily(day, sleep: 430, restingHr: 52, hrv: 61)])
    }

    func testARowThatHoldsAnythingIsLeftAlone() async throws {
        let store = try await WhoopStore.inMemory()
        let day = "2026-10-01"
        let kept = AppleDaily(day: day, steps: nil, activeKcal: 300, basalKcal: nil, vo2max: nil, avgHr: nil, maxHr: nil,
                              walkingHr: nil, weightKg: 80)
        try await store.upsertAppleDaily([kept], deviceId: device)
        try await store.upsertDailyMetrics([daily(day, restingHr: 50)], deviceId: device)
        try await store.upsertMetricSeries([MetricPoint(day: day, key: "steps", value: 9000),
                                            MetricPoint(day: day, key: "active_kcal", value: 510),
                                            MetricPoint(day: day, key: "asleep_min", value: 430)], deviceId: device)
        _ = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24")
        let apple = try await store.appleDaily(deviceId: device, from: day, to: day)
        XCTAssertEqual(apple, [kept])
        let rows = try await store.dailyMetrics(deviceId: device, from: day, to: day)
        XCTAssertEqual(rows, [daily(day, restingHr: 50)])
    }

    func testItGoesInPiecesAndOnlyOnce() async throws {
        let store = try await WhoopStore.inMemory()
        let days = (1...5).map { "2026-10-0\($0)" }
        try await store.upsertAppleDaily(days.map { emptied($0) }, deviceId: device)
        try await store.upsertMetricSeries(days.map { MetricPoint(day: $0, key: "steps", value: 1000) }, deviceId: device)
        func filled() async throws -> Int {
            try await store.appleDaily(deviceId: device, from: "2026-10-01", to: "2026-10-05").filter { $0.steps == 1000 }.count
        }
        var more = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24", limit: 2)
        var count = try await filled()
        XCTAssertTrue(more); XCTAssertEqual(count, 2)
        more = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24", limit: 2)
        count = try await filled()
        XCTAssertTrue(more); XCTAssertEqual(count, 4)
        more = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24", limit: 2)
        count = try await filled()
        XCTAssertFalse(more); XCTAssertEqual(count, 5)

        // A day emptied after that is not looked at again.
        try await store.upsertAppleDaily([emptied("2026-10-03")], deviceId: device)
        more = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24", limit: 2)
        count = try await filled()
        XCTAssertFalse(more); XCTAssertEqual(count, 4)
    }

    func testRecentDaysAreLeftToHealth() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertAppleDaily([emptied("2026-12-20")], deviceId: device)
        try await store.upsertMetricSeries([MetricPoint(day: "2026-12-20", key: "steps", value: 9000)], deviceId: device)
        _ = try await store.repairEmptiedHealthDays(deviceId: device, before: "2026-11-24")
        let rows = try await store.appleDaily(deviceId: device, from: "2026-12-20", to: "2026-12-20")
        XCTAssertEqual(rows, [emptied("2026-12-20")])
    }
}
