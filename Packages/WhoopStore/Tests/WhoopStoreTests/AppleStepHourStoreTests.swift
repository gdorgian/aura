import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

final class AppleStepHourStoreTests: XCTestCase {
    func testUpsertIsIdempotentByNaturalKey() async throws {
        let store = try await WhoopStore.inMemory()
        let n1 = try await store.upsertAppleStepHours([(ts: 1_000, steps: 120)], deviceId: "apple-health")
        XCTAssertEqual(n1, 1)

        // Re-import the same hour with a revised count → overwrite in place, still one row.
        let n2 = try await store.upsertAppleStepHours([(ts: 1_000, steps: 250)], deviceId: "apple-health")
        XCTAssertEqual(n2, 1)

        let rows = try await store.appleStepHours(deviceId: "apple-health", fromTs: 0, toTs: 10_000)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.ts, 1_000)
        XCTAssertEqual(rows.first?.steps, 250)
    }

    func testRangeReadReturnsOldestFirstWithinBoundsInclusive() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertAppleStepHours([
            (ts: 3_600, steps: 100),   // hour 1
            (ts: 7_200, steps: 200),   // hour 2
            (ts: 10_800, steps: 300),  // hour 3
        ], deviceId: "apple-health")

        // Inclusive bounds: both edges of the range are included.
        let rows = try await store.appleStepHours(deviceId: "apple-health", fromTs: 3_600, toTs: 10_800)
        XCTAssertEqual(rows.map(\.ts), [3_600, 7_200, 10_800])
        XCTAssertEqual(rows.map(\.steps), [100, 200, 300])

        // A narrower window excludes rows outside it.
        let narrow = try await store.appleStepHours(deviceId: "apple-health", fromTs: 3_601, toTs: 10_799)
        XCTAssertEqual(narrow.map(\.ts), [7_200])

        // A different device sees no rows.
        let other = try await store.appleStepHours(deviceId: "my-whoop", fromTs: 0, toTs: 100_000)
        XCTAssertTrue(other.isEmpty)
    }

    func testUpsertPartitionsByDevice() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertAppleStepHours([(ts: 1_000, steps: 50)], deviceId: "apple-health")
        _ = try await store.upsertAppleStepHours([(ts: 1_000, steps: 999)], deviceId: "other-device")

        let mine = try await store.appleStepHours(deviceId: "apple-health", fromTs: 0, toTs: 10_000)
        XCTAssertEqual(mine.count, 1)
        XCTAssertEqual(mine.first?.steps, 50)

        let others = try await store.appleStepHours(deviceId: "other-device", fromTs: 0, toTs: 10_000)
        XCTAssertEqual(others.count, 1)
        XCTAssertEqual(others.first?.steps, 999)
    }

    // MARK: - Hours the strap missed

    private let hour = 3_600

    /// Phone steps in hours 0 to 9; the strap records hours 2 to 4 and 7 to 8.
    private func wornAndOff() async throws -> WhoopStore {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertAppleStepHours((0..<10).map { (ts: 490_000 * hour + $0 * hour, steps: 100 + $0) },
                                                 deviceId: "apple-health")
        let worn = [2, 3, 4, 7, 8].flatMap { h in
            stride(from: 0, to: hour, by: 600).map { 490_000 * hour + h * hour + $0 }
        }
        _ = try await store.insert(Streams(hr: worn.map { HRSample(ts: $0, bpm: 60) },
                                           steps: worn.map { StepSample(ts: $0, counter: 5) }), deviceId: "strap")
        return store
    }

    private func missed(_ store: WhoopStore, by straps: [String]) async throws -> [Int] {
        try await store.appleStepHours(deviceId: "apple-health", missedBy: straps, fromTs: 0, toTs: Int(Int32.max) * 10)
            .map { $0.ts / hour - 490_000 }
    }

    func testOnlyHoursWithoutAStrapReadingAreThePhones() async throws {
        let store = try await wornAndOff()
        // Hour 9 comes after the strap's newest reading, so it may still sync.
        let hours = try await missed(store, by: ["strap"])
        XCTAssertEqual(hours, [0, 1, 5, 6])
    }

    func testLiveHeartRateDoesNotMakeUnsyncedHoursMissed() async throws {
        let store = try await wornAndOff()
        _ = try await store.upsertAppleStepHours([(ts: 490_000 * hour + 10 * hour, steps: 90)], deviceId: "apple-health")
        _ = try await store.insert(Streams(hr: [HRSample(ts: 490_000 * hour + 12 * hour, bpm: 60)]), deviceId: "strap")
        let hours = try await missed(store, by: ["strap"])
        XCTAssertEqual(hours, [0, 1, 5, 6])
    }

    func testOneReadingMakesTheHourTheStraps() async throws {
        let store = try await wornAndOff()
        _ = try await store.insert(Streams(hr: [HRSample(ts: 490_000 * hour + 6 * hour - 1, bpm: 60)]), deviceId: "strap")
        _ = try await store.insert(Streams(steps: [StepSample(ts: 490_000 * hour + 6 * hour, counter: 5)]), deviceId: "strap")
        let hours = try await missed(store, by: ["strap"])
        XCTAssertEqual(hours, [0, 1])
    }

    func testAnotherStrapsHoursAreNotMissed() async throws {
        let store = try await wornAndOff()
        _ = try await store.insert(Streams(hr: [HRSample(ts: 490_000 * hour + 5 * hour + 30, bpm: 60)]), deviceId: "old-strap")
        let both = try await missed(store, by: ["strap", "old-strap"])
        XCTAssertEqual(both, [0, 1, 6])
        let none = try await missed(store, by: [])
        XCTAssertTrue(none.isEmpty)
        let unworn = try await missed(store, by: ["never-worn"])
        XCTAssertTrue(unworn.isEmpty)
    }
}
