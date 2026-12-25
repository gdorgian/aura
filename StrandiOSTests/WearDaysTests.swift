import XCTest
import WhoopStore
import WhoopProtocol
@testable import NOOP_Staging

/// The strap page's week flames: a day read mid-day is read again until a sync passes its end, and a complete
/// day is never read again.
@MainActor
final class WearDaysTests: XCTestCase {
    override func setUp() { UserDefaults.bookkeeping(moving: []).removeObject(forKey: WearDays.secondsKey) }
    override func tearDown() { UserDefaults.bookkeeping(moving: []).removeObject(forKey: WearDays.secondsKey) }

    func testADayReadMidDayEndsWholeAndACompleteDayIsNotReadAgain() async throws {
        let cal = WearDays.calendar
        // Wednesday 25 Nov 2026; Tuesday before it and Thursday after it are in the same week.
        let wed = cal.date(from: DateComponents(year: 2026, month: 11, day: 25))!
        let tue = cal.date(byAdding: .day, value: -1, to: wed)!
        let thu = cal.date(byAdding: .day, value: 1, to: wed)!
        func rows(_ day: Date, from: Int, to: Int) -> Streams {
            let t0 = Int(day.timeIntervalSince1970)
            return Streams(hr: (from..<to).map { HRSample(ts: t0 + $0, bpm: 60) })
        }
        func seconds(_ shown: WearDays.Shown?, _ day: Date) -> Double? {
            shown?.week.first { cal.isDate($0.date, inSameDayAs: day) }?.seconds
        }

        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "test-wear-\(UUID().uuidString)")
        repo.setStoreForTesting(store)
        _ = try await store.insert(rows(wed, from: 0, to: 5 * 3600), deviceId: repo.deviceId)
        _ = try await store.insert(rows(tue, from: 0, to: 6 * 3600), deviceId: repo.deviceId)

        let wear = WearDays()
        await wear.make(repo: repo, syncedThrough: wed.addingTimeInterval(11 * 3600), backfilling: false,
                        now: wed.addingTimeInterval(12 * 3600))
        XCTAssertEqual(seconds(wear.shown, wed), 5 * 3600)
        XCTAssertEqual(seconds(wear.shown, tue), 6 * 3600)

        // The rest of Wednesday comes over, and rows land in Tuesday, which the first sync already passed.
        _ = try await store.insert(rows(wed, from: 5 * 3600, to: 86_400), deviceId: repo.deviceId)
        _ = try await store.insert(rows(tue, from: 6 * 3600, to: 8 * 3600), deviceId: repo.deviceId)

        await wear.make(repo: repo, syncedThrough: thu.addingTimeInterval(7 * 3600), backfilling: false,
                        now: thu.addingTimeInterval(8 * 3600))
        XCTAssertEqual(seconds(wear.shown, wed), 86_400, "the day cached mid-day ends with the whole day")
        XCTAssertEqual(seconds(wear.shown, tue), 6 * 3600, "a complete day is not read again")
        let kept = UserDefaults.bookkeeping(moving: []).dictionary(forKey: WearDays.secondsKey) as? [String: Int]
        XCTAssertEqual(kept?[Repository.localDayKey(wed)], 86_400)
    }
}
