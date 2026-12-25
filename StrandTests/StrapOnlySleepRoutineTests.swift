import XCTest
import Foundation
import WhoopStore
@testable import NOOP_Staging

/// A strap worn over Bluetooth banks every night under the computed ("-noop") source. The usual routine
/// (Water's drinking window, late caffeine) and the logged wake times read imported nights only, so a
/// strap-only wearer got the 23:00 / 07:00 defaults.
final class StrapOnlySleepRoutineTests: XCTestCase {

    private let canonicalId = "my-whoop"

    private func session(_ start: Date, hours: Double) -> CachedSleepSession {
        let s = Int(start.timeIntervalSince1970)
        return CachedSleepSession(startTs: s, endTs: s + Int(hours * 3600), efficiency: 0.9, restingHr: 52,
                                  avgHrv: 70, stagesJSON: nil, stagingSparse: true)
    }

    @MainActor
    func testUsualRoutineReadsStrapNightsAndSkipsNaps() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertDevice(id: canonicalId, mac: nil, name: "WHOOP")

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var rows: [CachedSleepSession] = []
        for back in 2...4 {
            let day = cal.date(byAdding: .day, value: -back, to: today)!
            // Asleep 00:30, up 08:15; a 40-minute nap at 15:00 the same day.
            rows.append(session(day.addingTimeInterval(30 * 60), hours: 7.75))
            rows.append(session(day.addingTimeInterval(15 * 3600), hours: 40.0 / 60))
        }
        _ = try await store.upsertSleepSessions(rows, deviceId: canonicalId + "-noop")

        let repo = Repository(deviceId: canonicalId)
        repo.setStoreForTesting(store)

        let routine = await repo.usualRoutine()
        XCTAssertEqual(routine.bedtime, 30, "bedtime from the strap's nights, not the 23:00 default")
        XCTAssertEqual(routine.wake, 8 * 60 + 15, "wake from the strap's nights, not the 07:00 default")

        let wakes = await repo.logWakes()
        XCTAssertEqual(wakes.count, 3, "the three strap nights, no naps")
    }
}
