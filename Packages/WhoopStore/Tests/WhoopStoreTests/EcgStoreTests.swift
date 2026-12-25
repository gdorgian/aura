import XCTest
@testable import WhoopStore

/// A reading recorded in the app saves with its packets and reads back as the trace, gaps kept.
final class EcgStoreTests: XCTestCase {
    func testARecordedReadingSavesAndReadsBackWithItsGap() async throws {
        let path = NSTemporaryDirectory() + "ecg-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try await WhoopStore(path: path)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let reading = NewEcgReading(
            id: "ecg_1", deviceId: "my-whoop", wrist: "left", start: start, end: start.addingTimeInterval(31),
            strapTerminalTs: 5000, resultCode: 1, category: "sinusRhythm", averageHr: 64, variabilityRaw: nil,
            quality: 3, unreadableMask: 0, interruptions: 1, status: "completed",
            packets: [.init(sequence: 1, strapSeconds: 10, strapSubseconds: 0, samples: [1, -1, 300]),
                      .init(sequence: 2, strapSeconds: nil, strapSubseconds: nil, samples: nil),
                      .init(sequence: 4, strapSeconds: 12, strapSubseconds: 0, samples: [-32768, 32767])])
        try await store.saveEcgReading(reading)
        try await store.saveEcgReading(reading)   // the same id replaces, never doubles

        let readings = try await store.ecgReadings()
        XCTAssertEqual(readings.count, 1)
        XCTAssertEqual(readings[0].category, "sinusRhythm")
        XCTAssertEqual(readings[0].sampleCount, 5)
        XCTAssertEqual(readings[0].averageHr, 64)
        let trace = try await store.ecgTrace(readingId: "ecg_1")
        XCTAssertEqual(trace, [[1, -1, 300], [-32768, 32767]])
    }
}
