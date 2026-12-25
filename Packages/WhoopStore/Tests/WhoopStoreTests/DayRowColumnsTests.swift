import XCTest
@testable import WhoopStore

/// The day and sleep reads take their columns by position. A value of its own in every column, and rows with
/// none, come back as they were written.
final class DayRowColumnsTests: XCTestCase {

    private let full = DailyMetric(day: "2026-12-23", totalSleepMin: 401.5, efficiency: 0.91, deepMin: 62.5, remMin: 93.5,
                                   lightMin: 245.5, disturbances: 7, restingHr: 51, avgHrv: 64.25, recovery: 71.5,
                                   strain: 43.75, exerciseCount: 2, spo2Pct: 96.5, skinTempDevC: -0.35, respRateBpm: 14.25,
                                   steps: 8_123, activeKcalEst: 512.5, spo2Red: 1_201, spo2Ir: 1_302, avgSdnn: 88.5,
                                   skinTempC: 33.75, sleepHrOnly: true)
    private let bare = DailyMetric(day: "2026-12-24", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                                   lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil,
                                   strain: nil, exerciseCount: nil)

    func testEveryDayColumn() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics([full, bare], deviceId: "dev1")
        let range = try await store.dailyMetrics(deviceId: "dev1", from: "2026-12-01", to: "2026-12-31")
        XCTAssertEqual(range, [full, bare])
        let page = try await store.dailyMetrics(deviceId: "dev1", before: "2026-12-31", limit: 5)
        XCTAssertEqual(page, [bare, full])
        let none = try await store.dailyMetrics(deviceId: "other", from: "2026-12-01", to: "2026-12-31")
        XCTAssertEqual(none, [])
    }

    func testEverySleepColumn() async throws {
        let store = try await WhoopStore.inMemory()
        let edited = CachedSleepSession(startTs: 1_000, endTs: 30_000, efficiency: 0.93, restingHr: 49, avgHrv: 71.5,
                                        stagesJSON: "[]", userEdited: true, startTsAdjusted: 1_600, stagingSparse: true,
                                        deviceId: "dev1")
        let bare = CachedSleepSession(startTs: 90_000, endTs: 99_000, efficiency: nil, restingHr: nil, avgHrv: nil,
                                      stagesJSON: nil, deviceId: "dev1")
        _ = try await store.upsertSleepSessions([edited, bare], deviceId: "dev1")
        try await store.registryWriter.write { db in
            try db.execute(sql: "UPDATE sleepSession SET userEdited = 1, startTsAdjusted = 1600, stagingSparse = 1 WHERE startTs = 1000")
        }
        let read = try await store.sleepSessions(deviceId: "dev1", from: 0, to: 100_000, limit: 10)
        XCTAssertEqual(read, [edited, bare])
    }
}
