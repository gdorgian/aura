import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Exports give a night's efficiency in percent; the store's column holds the 0-1 fraction Rest reads. Until
/// 24 Nov 2026 the import stored the percent, so every imported night's Rest read near full.
final class ImportEfficiencyTests: XCTestCase {

    func testAFitbitExportNightIsStoredAsAFraction() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fitbit-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sleep = """
        [ { "dateOfSleep": "2026-06-01", "startTime": "2026-05-31T23:00:00.000",
            "endTime": "2026-06-01T06:00:00.000", "minutesAsleep": 400, "minutesAwake": 20,
            "efficiency": 94,
            "levels": { "summary": {
              "deep": { "minutes": 80 }, "light": { "minutes": 220 },
              "rem": { "minutes": 100 }, "wake": { "minutes": 20 } } } } ]
        """
        try Data(sleep.utf8).write(to: folder.appendingPathComponent("sleep-2026-06-01.json"))
        let store = try await WhoopStore.inMemory()
        try await WearableImporter.importExport(url: folder, into: store)

        let days = try await store.dailyMetrics(deviceId: "fitbit-import", from: "2026-06-01", to: "2026-06-01")
        XCTAssertEqual(try XCTUnwrap(days.first?.efficiency), 0.94, accuracy: 1e-9)
        let nights = try await store.sleepSessions(deviceId: "fitbit-import", from: 0, to: Int(Int32.max), limit: 10)
        XCTAssertEqual(try XCTUnwrap(nights.first?.efficiency), 0.94, accuracy: 1e-9)
    }

    /// An export without an efficiency gets one worked out from its minutes or its stages, also a fraction. The Mi
    /// Fitness import uses the same two.
    func testWorkedOutEfficiencyIsAFraction() throws {
        XCTAssertEqual(try XCTUnwrap(WearableImporter.sleepEfficiency(total: 420, awake: 60)), 0.875, accuracy: 1e-9)
        let segs: [[String: Any]] = [["start": 0, "end": 3_000, "stage": "light"],
                                     ["start": 3_000, "end": 4_000, "stage": "wake"]]
        XCTAssertEqual(try XCTUnwrap(WearableImporter.efficiency(segs: segs, start: 0, end: 4_000)), 0.75, accuracy: 1e-9)
    }
}
