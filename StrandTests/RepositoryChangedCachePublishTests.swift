import XCTest
import Combine
import Foundation
import WhoopStore
@testable import NOOP_Staging

/// A refresh assigns only the caches that changed. An equal assignment still runs the property's `didSet`
/// (the publishers, the sleeps' refile) and tells every observer, so a refresh that moved one day's score
/// must leave the sleeps and the loaded flag alone.
@MainActor
final class RepositoryChangedCachePublishTests: XCTestCase {

    private func metric(day: String, recovery: Double) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 420, efficiency: 0.9, deepMin: 90, remMin: 100, lightMin: 230,
                    disturbances: 2, restingHr: 52, avgHrv: 70, recovery: recovery, strain: 8, exerciseCount: 0,
                    spo2Pct: nil, skinTempDevC: nil, respRateBpm: 14, steps: nil, activeKcalEst: nil)
    }

    func testARefreshThatMovesOneScoreLeavesTheUnchangedCachesAlone() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: "my-whoop", mac: nil, name: "WHOOP")
        let day = Repository.localDayKey(Date().addingTimeInterval(-2 * 86_400))
        let night = Int(Date().timeIntervalSince1970) - 2 * 86_400
        _ = try await store.upsertDailyMetrics([metric(day: day, recovery: 60)], deviceId: "my-whoop-noop")
        _ = try await store.upsertSleepSessions(
            [CachedSleepSession(startTs: night, endTs: night + 7 * 3_600, efficiency: 0.9,
                                restingHr: 52, avgHrv: 60, stagesJSON: nil)],
            deviceId: "my-whoop-noop")

        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        await repo.refresh()
        XCTAssertTrue(repo.loaded)
        XCTAssertEqual(repo.sleeps.count, 1)
        let seqBefore = repo.refreshSeq

        var loadedSends = 0
        let watch = repo.loadedPublisher.sink { _ in loadedSends += 1 }
        defer { watch.cancel() }
        XCTAssertEqual(loadedSends, 1, "the publisher hands its current value on subscribe")

        var sleepsTold = false
        withObservationTracking { _ = repo.sleeps } onChange: { sleepsTold = true }

        _ = try await store.upsertDailyMetrics([metric(day: day, recovery: 75)], deviceId: "my-whoop-noop")
        await repo.refresh()

        XCTAssertEqual(repo.days.first(where: { $0.day == day })?.recovery, 75, "the moved score is published")
        XCTAssertEqual(repo.refreshSeq, seqBefore + 1, "a real change still bumps once")
        XCTAssertEqual(loadedSends, 1, "loaded was already true: it is not set again")
        XCTAssertFalse(sleepsTold, "the sleeps did not change: they are not assigned again")
    }
}
