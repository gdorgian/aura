import XCTest
import WhoopStore
@testable import NOOP_Staging

/// A refresh over the recent past (after a sync, after a score pass) replaces only its own window. It used to
/// replace everything: the app held 120 days until the next full refresh, and every page reloaded twice per sync
/// because the "nothing changed" check compared 120 days with the full history (found 9 Dec 2026).
@MainActor
final class RepositoryRecentRefreshTests: XCTestCase {
    /// 121, not the app's 120: the same path, without the save of the recent caches to this phone's disk.
    private let recent = 121

    private func day(_ back: Int) -> String { Repository.dayString(Date().addingTimeInterval(-Double(back) * 86_400)) }

    private func night(_ back: Int, hrv: Double = 40) -> DailyMetric {
        DailyMetric(day: day(back), totalSleepMin: 420, efficiency: 0.9, deepMin: 80, remMin: 90, lightMin: 250,
                    disturbances: nil, restingHr: 58, avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil)
    }

    private func repo(_ backs: [Int]) async throws -> (Repository, WhoopStore) {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics(backs.map { night($0) }, deviceId: "my-whoop")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        return (repo, store)
    }

    func testAShortRefreshKeepsOlderDaysAndPublishesNothingWhenNothingChanged() async throws {
        let (repo, _) = try await repo([1, 2, 50, 150, 300])
        await repo.refresh()
        XCTAssertEqual(repo.days.map(\.day), [300, 150, 50, 2, 1].map(day))
        let published = repo.refreshSeq
        await repo.refresh(days: recent)
        XCTAssertEqual(repo.days.map(\.day), [300, 150, 50, 2, 1].map(day), "the days before the window stay")
        XCTAssertEqual(repo.refreshSeq, published, "the same data: no page reloads")
    }

    func testAShortRefreshShowsWhatChangedInsideItsWindow() async throws {
        let (repo, store) = try await repo([1, 2, 50, 150, 300])
        await repo.refresh()
        let published = repo.refreshSeq
        _ = try await store.upsertDailyMetrics([night(0, hrv: 55), night(2, hrv: 61)], deviceId: "my-whoop")
        await repo.refresh(days: recent)
        XCTAssertEqual(repo.days.map(\.day), [300, 150, 50, 2, 1, 0].map(day))
        XCTAssertEqual(repo.days.first { $0.day == day(2) }?.avgHrv, 61)
        XCTAssertEqual(repo.days.first { $0.day == day(150) }?.avgHrv, 40)
        XCTAssertEqual(repo.refreshSeq, published + 1, "one publish for the change")
        await repo.refresh()
        XCTAssertEqual(repo.refreshSeq, published + 1, "the full read finds what is already shown")
    }

    /// A day at the window's far edge is read without the days just before it, so the days already held win there.
    func testTheWindowsEdgeStaysAsHeld() async throws {
        let edge = recent - 1
        let (repo, store) = try await repo([1, edge, 300])
        await repo.refresh()
        _ = try await store.upsertDailyMetrics([night(edge, hrv: 70)], deviceId: "my-whoop")
        await repo.refresh(days: recent)
        XCTAssertEqual(repo.days.first { $0.day == day(edge) }?.avgHrv, 40)
        await repo.refresh()
        XCTAssertEqual(repo.days.first { $0.day == day(edge) }?.avgHrv, 70)
    }

    /// A newer refresh makes an older one drop its result. Started together, in either order, all history is read.
    func testAShortRefreshThatOvertakesAFullOneStillReadsAllHistory() async throws {
        let (repo, _) = try await repo([1, 2, 50, 150, 300])
        async let full: Void = repo.refresh()
        async let short: Void = repo.refresh(days: recent)
        _ = await (full, short)
        XCTAssertEqual(repo.days.map(\.day), [300, 150, 50, 2, 1].map(day))
    }

    /// After a recent edit the refresh reads only the recent window, laid over the history, and shows exactly what
    /// a full refresh shows, also with a Fitbit's days and nights beside the strap's. An older edit reads all.
    func testARefreshAfterAnEditShowsWhatAFullRefreshShows() async throws {
        let backs = [1, 2, 3, 50, 119, 150, 200, 300]
        let (repo, store) = try await repo(backs)
        let fitbit = Repository.fitbitHealthSource
        _ = try await store.upsertDailyMetrics(backs.map { night($0, hrv: 70) } + [night(0, hrv: 72)], deviceId: fitbit)
        let now = Int(Date().timeIntervalSince1970)
        func sleep(_ back: Int, _ hours: Int) -> CachedSleepSession {
            let start = now - back * 86_400
            return CachedSleepSession(startTs: start, endTs: start + hours * 3600, efficiency: 0.9,
                                      restingHr: 55, avgHrv: 50, stagesJSON: nil)
        }
        _ = try await store.upsertSleepSessions([1, 2, 150, 300].map { sleep($0, 7) }, deviceId: "my-whoop")
        _ = try await store.upsertSleepSessions([0, 3, 150, 200].map { sleep($0, 8) }, deviceId: fitbit)
        await repo.refresh()

        func assertSameAsFull(_ line: UInt = #line) async {
            let full = Repository(deviceId: "my-whoop")
            full.setStoreForTesting(store)
            await full.refresh()
            XCTAssertEqual(repo.days, full.days, line: line)
            XCTAssertEqual(repo.sleeps, full.sleeps, line: line)
            XCTAssertEqual(repo.importedSleep, full.importedSleep, line: line)
            XCTAssertEqual(repo.vitalRows, full.vitalRows, line: line)
            XCTAssertEqual(repo.measureOwnersByDay, full.measureOwnersByDay, line: line)
            XCTAssertEqual(repo.dayOwnersByDay, full.dayOwnersByDay, line: line)
            XCTAssertEqual(repo.activeKcalDays, full.activeKcalDays, line: line)
            XCTAssertEqual(repo.strapWornSecondsByDay, full.strapWornSecondsByDay, line: line)
            XCTAssertEqual(repo.chargeBaselines, full.chargeBaselines, line: line)
        }

        _ = try await store.upsertDailyMetrics([night(2, hrv: 61)], deviceId: "my-whoop")
        _ = try await store.upsertSleepSessions([sleep(1, 9)], deviceId: fitbit)
        await repo.refresh(changedSince: Date().addingTimeInterval(-2 * 86_400))
        await assertSameAsFull()

        // The recent read leaves an older day as held: proof the window path ran.
        _ = try await store.upsertDailyMetrics([night(150, hrv: 66)], deviceId: "my-whoop")
        await repo.refresh(changedSince: Date().addingTimeInterval(-2 * 86_400))
        XCTAssertEqual(repo.days.first { $0.day == day(150) }?.avgHrv, 40)
        await repo.refresh(changedSince: Date().addingTimeInterval(-150 * 86_400))
        XCTAssertEqual(repo.days.first { $0.day == day(150) }?.avgHrv, 66)
        await assertSameAsFull()
    }

    /// With nothing held yet (a launch), the short refresh is all there is.
    func testTheFirstShortRefreshShowsItsWindow() async throws {
        let (repo, _) = try await repo([1, 2, 50, 150, 300])
        await repo.refresh(days: recent)
        XCTAssertEqual(repo.days.map(\.day), [50, 2, 1].map(day))
        await repo.refresh()
        XCTAssertEqual(repo.days.map(\.day), [300, 150, 50, 2, 1].map(day))
    }
}
