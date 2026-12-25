import XCTest
import WhoopProtocol
@testable import WhoopStore

/// A source that rewrites a window of heart rate at another rate clears it first (`deleteHrSamples`).
final class HrSampleDeleteTests: XCTestCase {
    func testDeletesOnlyThatDevicesWindow() async throws {
        let store = try await WhoopStore.inMemory()
        let streams = Streams(hr: [HRSample(ts: 100, bpm: 60), HRSample(ts: 200, bpm: 61), HRSample(ts: 300, bpm: 62)])
        _ = try await store.insert(streams, deviceId: "fitbit-health")
        _ = try await store.insert(streams, deviceId: "my-whoop")

        let deleted = try await store.deleteHrSamples(deviceId: "fitbit-health", from: 100, to: 300)
        XCTAssertEqual(deleted, 2)
        let fitbit = try await store.hrSamples(deviceId: "fitbit-health", from: 0, to: 1_000, limit: 10)
        XCTAssertEqual(fitbit.map(\.ts), [300], "the end is exclusive")
        let strap = try await store.hrSamples(deviceId: "my-whoop", from: 0, to: 1_000, limit: 10)
        XCTAssertEqual(strap.count, 3, "another device's samples stay")
    }
}
