import XCTest
import ZIPFoundation
@testable import StrandImport

/// A stopped import saves nothing, and a stop can never land in the middle of the saving.
final class ImportControlTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-control-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [ImportControl.Step] = []
        func add(_ step: ImportControl.Step) { lock.withLock { list.append(step) } }
        var all: [ImportControl.Step] { lock.withLock { list } }
        var fractions: [Double] { all.compactMap { if case .reading(let f) = $0 { return f }; return nil } }
    }

    /// An Apple Health export of about 1.5 MB, plain or zipped.
    private func appleExport(zipped: Bool) throws -> URL {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<HealthData locale=\"en\">\n"
        for i in 0..<6_000 {
            let time = String(format: "2026-0%d-%02d %02d:%02d:00 +0000", 1 + i / 3_000, 1 + (i / 120) % 28, (i / 60) % 24, i % 60)
            xml += " <Record type=\"HKQuantityTypeIdentifierHeartRate\" sourceName=\"Watch \(i % 3)\" unit=\"count/min\" "
                + "startDate=\"\(time)\" endDate=\"\(time)\" value=\"\(50 + i % 90)\"/>\n"
        }
        let file = dir.appendingPathComponent("export.xml")
        try (xml + "</HealthData>\n").write(to: file, atomically: true, encoding: .utf8)
        guard zipped else { return file }
        let zip = dir.appendingPathComponent("export.zip")
        try Archive(url: zip, accessMode: .create).addEntry(with: "apple_health_export/export.xml", fileURL: file, compressionMethod: .deflate)
        return zip
    }

    func testProgressRisesToTheEndOnceForEachPercent() throws {
        for zipped in [false, true] {
            let steps = Steps(), url = try appleExport(zipped: zipped)
            let control = ImportControl { steps.add($0) }
            let result = try ImportControl.$current.withValue(control) { try AppleHealthImporter(retainRawSamples: false).import(from: url) }
            XCTAssertEqual(steps.fractions, steps.fractions.sorted())
            XCTAssertEqual(Set(steps.fractions).count, steps.fractions.count)
            XCTAssertGreaterThan(steps.fractions.count, 10)
            XCTAssertEqual(steps.fractions.last, 1)
            XCTAssertEqual(result, try AppleHealthImporter(retainRawSamples: false).import(from: url), "the same result as without it")
        }
    }

    /// The tolerant parser keeps what it read of a broken file; a stop must not come back as such a result.
    func testAStopHalfwayGivesNoResultAndASecondReadGivesAll() throws {
        for zipped in [false, true] {
            let url = try appleExport(zipped: zipped)
            final class Box: @unchecked Sendable { var control: ImportControl? }
            let box = Box()
            let control = ImportControl { step in
                if case .reading(let fraction?) = step, fraction >= 0.5 { box.control?.stop() }
            }
            box.control = control
            XCTAssertThrowsError(try ImportControl.$current.withValue(control) {
                try AppleHealthImporter(retainRawSamples: false).import(from: url)
            }) { XCTAssertTrue($0 is ImportControl.Stopped, "\($0)") }
            XCTAssertTrue(control.isStopped)
            let again = try AppleHealthImporter(retainRawSamples: false).import(from: url)
            XCTAssertGreaterThan(again.summary.recordCount, 5_000)
        }
    }

    func testAStopWhileUnzippingLeavesNoFileBehind() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent((Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".scratch")
        func left() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []).filter { $0.hasPrefix("health-") }.sorted() }
        let before = left(), url = try appleExport(zipped: true), control = ImportControl()
        control.stop()
        XCTAssertThrowsError(try ImportControl.$current.withValue(control) { try AppleHealthImporter().import(from: url) }) {
            XCTAssertTrue($0 is ImportControl.Stopped)
        }
        XCTAssertEqual(left(), before)
    }

    func testAStoppedWhoopReadThrows() throws {
        try "Cycle start time,Recovery score %\n2026-01-01 00:00:00,50\n"
            .write(to: dir.appendingPathComponent("physiological_cycles.csv"), atomically: true, encoding: .utf8)
        let control = ImportControl()
        control.stop()
        XCTAssertThrowsError(try ImportControl.$current.withValue(control) { try WhoopExportImporter().import(from: dir) }) {
            XCTAssertTrue($0 is ImportControl.Stopped)
        }
    }

    func testOnceSavingStartedAStopIsRefused() throws {
        let steps = Steps(), control = ImportControl { steps.add($0) }
        try ImportControl.$current.withValue(control) {
            try ImportControl.beginSaving()
            XCTAssertFalse(control.stop())
            try ImportControl.check()
            try ImportControl.beginSaving()
        }
        XCTAssertFalse(control.isStopped)
        XCTAssertEqual(steps.all, [.saving])
    }

    func testAStopBeforeSavingKeepsTheSavingFromStarting() {
        let control = ImportControl()
        XCTAssertTrue(control.stop())
        XCTAssertThrowsError(try ImportControl.$current.withValue(control) { try ImportControl.beginSaving() })
        XCTAssertFalse(control.isSaving)
    }

    /// Stop and save at the same instant, many times: exactly one of them wins.
    func testOnlyOneOfStopAndSaveWins() {
        for _ in 0..<2_000 {
            let control = ImportControl()
            DispatchQueue.concurrentPerform(iterations: 2) { side in
                if side == 0 { control.stop() } else { try? ImportControl.$current.withValue(control) { try ImportControl.beginSaving() } }
            }
            XCTAssertNotEqual(control.isStopped, control.isSaving)
        }
    }

    /// Live connections write through the same importers without a control.
    func testWithoutAControlNothingChanges() throws {
        XCTAssertNoThrow(try ImportControl.beginSaving())
        XCTAssertNoThrow(try ImportControl.check())
    }
}
