import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Step 4 of the Fitbit work: HRV and resting HR lines keep going across a switch from WHOOP
/// to a Fitbit. A device that shares enough nights is matched onto the main device's scale; one that cannot be
/// matched shows its own values, marked, before or after the main device's days.
@MainActor
final class FitbitSwitchLineTests: XCTestCase {
    private func day(_ n: Int) -> String { String(format: "2026-10-%02d", n) }

    private func night(_ day: String, hrv: Double) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: 420, efficiency: 0.9, deepMin: 80, remMin: 90, lightMin: 250,
                    disturbances: nil, restingHr: 58, avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil)
    }

    private func repo(strap: [Int], fitbit: [Int]) async throws -> Repository {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertDailyMetrics(strap.map { night(day($0), hrv: 40) }, deviceId: "my-whoop")
        _ = try await store.upsertDailyMetrics(fitbit.map { night(day($0), hrv: 32) }, deviceId: "fitbit-health")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        return repo
    }

    private func withOrder(nights: [String]?, _ body: () async throws -> Void) async rethrows {
        let keys = ["noop.sources.order", "noop.sources.order.nights"]
        let saved = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.removeObject(forKey: "noop.sources.order")
        SourceOrder.setOverride(nights, for: .nights)
        try await body()
    }

    /// The 27 Nov bug: with the Fitbit first for Nights, the strap was read under the name "strap", which holds no
    /// rows, so its days were never matched and dropped out of the line.
    func testTheStrapsDaysStayWhenTheFitbitLeads() async throws {
        try await withOrder(nights: [SourceOrder.fitbit, SourceOrder.strap]) {
            let repo = try await repo(strap: Array(1...25), fitbit: Array(6...25))
            await repo.refresh(days: 4000)
            let line = await repo.combinedSeries(key: "hrv", fullHistory: true, dropUnmatched: true)
            let early = line.points.filter { $0.day < day(6) }
            XCTAssertEqual(early.count, 5, "the WHOOP-only nights before the Fitbit")
            XCTAssertEqual(try XCTUnwrap(early.first?.value), 32, accuracy: 0.001, "40 on the Fitbit's scale")
            XCTAssertEqual(early.first?.measured, 40)
            XCTAssertFalse(line.points.contains(where: \.ownScale), "20 shared nights: matched")
        }
    }

    /// A switch with no overlap: the Fitbit's nights come after WHOOP's on their own scale, marked.
    func testASwitchWithNoSharedNightsKeepsEachDevicesOwnValues() async throws {
        try await withOrder(nights: nil) {
            let repo = try await repo(strap: Array(1...10), fitbit: Array(11...20))
            await repo.refresh(days: 4000)
            let line = await repo.combinedSeries(key: "hrv", fullHistory: true, dropUnmatched: true)
            XCTAssertEqual(line.points.count, 20)
            let after = line.points.filter { $0.day > day(10) }
            XCTAssertTrue(after.allSatisfy { $0.ownScale && $0.value == 32 })
            XCTAssertTrue(line.points.filter { $0.day <= day(10) }.allSatisfy { !$0.ownScale && $0.value == 40 })
        }
    }

    /// A few unmatched Fitbit nights inside WHOOP's stretch stay off the line, so it never jumps between scales.
    func testUnmatchedNightsInsideTheMainDevicesDaysStayOff() async throws {
        try await withOrder(nights: nil) {
            let repo = try await repo(strap: [1, 2, 3, 7, 8, 9], fitbit: [4, 5, 12])
            await repo.refresh(days: 4000)
            let line = await repo.combinedSeries(key: "hrv", fullHistory: true, dropUnmatched: true)
            XCTAssertEqual(line.points.map(\.day), [1, 2, 3, 7, 8, 9, 12].map(day))
            XCTAssertEqual(line.points.last?.ownScale, true)
        }
    }

    func testTheChartMarksEachSwitch() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func p(_ n: Int, _ source: String, own: Bool) -> NoopMetricPoint {
            NoopMetricPoint(date: start.addingTimeInterval(Double(n) * 86_400), value: 40, source: source, ownScale: own)
        }
        let points = [p(0, "WHOOP", own: false), p(1, "WHOOP", own: false), p(2, "Fitbit Air", own: true),
                      p(3, "Fitbit Air", own: true), p(4, "Fitbit Air · measured 26", own: false)]
        XCTAssertEqual(NoopMetricChart.switches(points).map(\.date), [points[2].date, points[4].date])
    }
}
