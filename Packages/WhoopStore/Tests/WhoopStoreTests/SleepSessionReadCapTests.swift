import XCTest
@testable import WhoopStore

/// `sleepSessions` returns oldest first. When the window holds more rows than the cap, the rows it gives
/// up must be the oldest: every caller reads a window that ends at the present.
final class SleepSessionReadCapTests: XCTestCase {

    private func session(start: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: start + 100, efficiency: 0.9, restingHr: 50,
                           avgHrv: 60, stagesJSON: "[]", userEdited: false, startTsAdjusted: nil)
    }

    func testCapKeepsTheNewestRowsOldestFirst() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertSleepSessions([1000, 2000, 3000, 4000].map(session), deviceId: "dev")

        let capped = try await store.sleepSessions(deviceId: "dev", from: 0, to: 10_000, limit: 2)
        XCTAssertEqual(capped.map(\.startTs), [3000, 4000])

        let all = try await store.sleepSessions(deviceId: "dev", from: 0, to: 10_000, limit: 10)
        XCTAssertEqual(all.map(\.startTs), [1000, 2000, 3000, 4000])
    }
}
