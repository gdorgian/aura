import XCTest
@testable import WhoopStore

/// Two sleep reports made one after the other, or at once, keep to their own files.
final class ReportRunTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("report-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: scratch) }

    private func make(_ text: String) throws -> ReportRun {
        let run = ReportRun(in: scratch)
        try FileManager.default.createDirectory(at: run.work, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: run.work.appendingPathComponent("report.zip"))
        try Data(text.utf8).write(to: run.out)
        return run
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testTwoReportsAtOnceKeepTheirOwnFiles() throws {
        let first = try make("first")
        ReportRun.removeOld(in: scratch, running: [first])
        let second = try make("second")
        // The first ends and clears its own staging; the second is still being made.
        try FileManager.default.removeItem(at: first.work)
        XCTAssertEqual(try String(contentsOf: first.out, encoding: .utf8), "first")
        XCTAssertEqual(try String(contentsOf: second.out, encoding: .utf8), "second")
        XCTAssertTrue(exists(second.work.appendingPathComponent("report.zip")))
        XCTAssertEqual(first.out.lastPathComponent, "export.zip")
    }

    func testAFinishedReportStaysWhileItIsSharedThenGoes() throws {
        let finished = try make("shared")
        ReportRun.removeOld(in: scratch, running: [])
        XCTAssertTrue(exists(finished.out))
        ReportRun.removeOld(in: scratch, running: [], now: Date().addingTimeInterval(ReportRun.keptFor + 60))
        XCTAssertFalse(exists(finished.folder))
    }

    func testALongRunIsNeverRemovedAndOtherFilesAreLeftAlone() throws {
        let slow = try make("slow")
        let other = scratch.appendingPathComponent("backup-copy.sqlite")
        try Data("x".utf8).write(to: other)
        ReportRun.removeOld(in: scratch, running: [slow], now: Date().addingTimeInterval(86_400))
        XCTAssertTrue(exists(slow.out))
        XCTAssertTrue(exists(other))
    }
}
