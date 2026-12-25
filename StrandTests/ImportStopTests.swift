import XCTest
import StrandImport
import WhoopStore
@testable import NOOP_Staging

/// A stopped import writes no row, and importing the same file twice doubles none.
final class ImportStopTests: XCTestCase {
    private func makeWhoopFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-stop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try ("Cycle start time,Cycle end time,Cycle timezone,Recovery score %,Resting heart rate (bpm)\n"
            + "2024-01-02 06:30:00,2024-01-03 06:29:00,UTC+00:00,72,52\n"
            + "2024-01-03 06:30:00,2024-01-04 06:29:00,UTC+00:00,80,50\n")
            .write(to: dir.appendingPathComponent("physiological_cycles.csv"), atomically: true, encoding: .utf8)
        return dir
    }

    private func days(_ store: WhoopStore) async throws -> [DailyMetric] {
        try await store.dailyMetrics(deviceId: "my-whoop", from: "0000-00-00", to: "9999-99-99")
    }

    func testAStoppedImportWritesNothingAndTheNextOneIsWhole() async throws {
        let dir = try makeWhoopFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await WhoopStore.inMemory()
        let control = ImportControl()
        control.stop()
        do {
            _ = try await ImportControl.$current.withValue(control) {
                try await WhoopImporter.importExport(url: dir, into: store, deviceId: "my-whoop")
            }
            XCTFail("a stopped import must throw")
        } catch { XCTAssertTrue(error is ImportControl.Stopped) }
        let none = try await days(store)
        XCTAssertTrue(none.isEmpty)

        try await WhoopImporter.importExport(url: dir, into: store, deviceId: "my-whoop")
        let once = try await days(store)
        XCTAssertEqual(once.count, 2)
        try await WhoopImporter.importExport(url: dir, into: store, deviceId: "my-whoop")
        let twice = try await days(store)
        XCTAssertEqual(twice, once)
    }
}
