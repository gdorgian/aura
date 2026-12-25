import XCTest
@testable import WhoopStore

final class LabReportFoldersTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("lab-folders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func write(_ text: String, _ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// B07: Replace moves the phone's pages aside whole, so only the backup's are listed and none is deleted.
    func testReplaceMovesThePagesAsideWithoutDeletingThem() throws {
        let root = base.appendingPathComponent("LabReports", isDirectory: true)
        try write("march 15", "2026-03-15/1.jpg", in: root)
        let aside = try XCTUnwrap(LabReportFolders.moveAside(root: root, stamp: "2026-12-21-090000"))
        XCTAssertEqual(aside.lastPathComponent, "LabReports-replaced-2026-12-21-090000")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "the active folder is empty for the backup's pages")
        XCTAssertEqual(try String(contentsOf: aside.appendingPathComponent("2026-03-15/1.jpg"), encoding: .utf8), "march 15")
        XCTAssertNil(LabReportFolders.moveAside(root: root, stamp: "2026-12-21-090001"), "nothing left to move")
    }

    /// A stamped name already taken (two restores in one second): the pages go to the next free name, and the
    /// copy already there stays as it was.
    func testAnOccupiedNameKeepsBothCopies() throws {
        let root = base.appendingPathComponent("LabReports", isDirectory: true)
        try write("page", "2026-03-15/1.jpg", in: root)
        try write("older", "LabReports-replaced-s/x", in: base)
        let aside = try XCTUnwrap(LabReportFolders.moveAside(root: root, stamp: "s"))
        XCTAssertEqual(aside.lastPathComponent, "LabReports-replaced-s-2")
        XCTAssertEqual(try String(contentsOf: aside.appendingPathComponent("2026-03-15/1.jpg"), encoding: .utf8), "page")
        XCTAssertEqual(try String(contentsOf: base.appendingPathComponent("LabReports-replaced-s/x"), encoding: .utf8), "older")
    }

    /// A move that fails leaves the pages where they are.
    func testAFailedMoveLeavesThePagesWhereTheyAre() throws {
        let root = base.appendingPathComponent("LabReports", isDirectory: true)
        try write("page", "2026-03-15/1.jpg", in: root)
        // A folder that cannot be written to: nothing can be moved out of it.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: base.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.path) }
        XCTAssertNil(LabReportFolders.moveAside(root: root, stamp: "s"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("2026-03-15/1.jpg").path))
    }

    private func files(under root: URL) throws -> [String: String] {
        var out: [String: String] = [:]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = walker?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
            out[path] = try String(contentsOf: url, encoding: .utf8)
        }
        return out
    }

    /// B05: a date from before 12.3.1 held two reports in one folder (a blood result typed in, an ECG with its
    /// note). Every file moves, unchanged, into that date's `legacy` report; a second run changes nothing.
    func testMigrationKeepsEveryFileOfTwoReportsOnOneDate() throws {
        let root = base.appendingPathComponent("LabReports", isDirectory: true)
        try write("typed", "2026-03-15/typed", in: root)
        try write("imaging page", "2026-03-15/1773570000000.jpg", in: root)
        try write("ecg page", "2026-03-15/1773570000500.jpg", in: root)
        try write(#"{"kind":"ECG","title":"ECG","note":"second"}"#, "2026-03-15/info.json", in: root)
        try write("other day", "2026-03-16/1773650000000.jpg", in: root)
        let new = UUID().uuidString
        try write(#"["a"]"#, "2026-03-16/\(new)/markers.json", in: root)

        try LabReportFolders.migrate(root: root)
        let expected = [
            "2026-03-15/legacy/typed": "typed",
            "2026-03-15/legacy/1773570000000.jpg": "imaging page",
            "2026-03-15/legacy/1773570000500.jpg": "ecg page",
            "2026-03-15/legacy/info.json": #"{"kind":"ECG","title":"ECG","note":"second"}"#,
            "2026-03-16/legacy/1773650000000.jpg": "other day",
            "2026-03-16/\(new)/markers.json": #"["a"]"#,
        ]
        XCTAssertEqual(try files(under: root), expected)
        try LabReportFolders.migrate(root: root)
        XCTAssertEqual(try files(under: root), expected, "a second run changes nothing")
    }

    /// Stopped after a partial copy: the original is still there, and the next run copies it again.
    func testAnInterruptedMigrationFinishesFromTheOriginal() throws {
        let root = base.appendingPathComponent("LabReports", isDirectory: true)
        try write("whole page", "2026-03-15/1.jpg", in: root)
        try write("half", "2026-03-15/legacy/1.jpg", in: root)
        try LabReportFolders.migrate(root: root)
        XCTAssertEqual(try files(under: root), ["2026-03-15/legacy/1.jpg": "whole page"])
    }

    /// Deleting one of two reports of a date takes only its own results; a `legacy` report keeps the date's
    /// results no other report lists.
    func testEachReportOwnsOnlyItsResults() throws {
        func row(_ id: String, _ day: String) -> LabMarkerRow {
            LabMarkerRow(id: id, deviceId: "d", markerKey: "ldl", category: "bloodPanel", day: day, takenAt: 0,
                         value: 1, valueText: nil, unit: "mmol/L", source: "manual", note: nil, referenceText: nil)
        }
        let root = base.appendingPathComponent("LabReports", isDirectory: true)
        let blood = UUID().uuidString, ecg = UUID().uuidString
        try write(#"["b1","b2"]"#, "2026-03-15/\(blood)/markers.json", in: root)
        try write("[]", "2026-03-15/\(ecg)/markers.json", in: root)
        try write("old page", "2026-03-15/legacy/1.jpg", in: root)
        let rows = [row("b1", "2026-03-15"), row("b2", "2026-03-15"), row("old", "2026-03-15"), row("next", "2026-03-16")]
        let day = root.appendingPathComponent("2026-03-15", isDirectory: true)

        func owned(_ report: String) -> [String] {
            let folder = day.appendingPathComponent(report, isDirectory: true)
            return LabReportFolders.owned(rows, day: "2026-03-15", markers: LabReportFolders.markers(in: folder),
                                          claimed: LabReportFolders.claimed(dayFolder: day, except: report)).map(\.id)
        }
        XCTAssertEqual(owned(blood), ["b1", "b2"])
        XCTAssertEqual(owned(ecg), [], "a document report owns no results")
        XCTAssertEqual(owned(LabReportFolders.legacyId), ["old"])
    }

    func testReportFolderNames() {
        XCTAssertTrue(LabReportFolders.isReportFolder("legacy"))
        XCTAssertTrue(LabReportFolders.isReportFolder(UUID().uuidString))
        for name in ["x", "..", "", "Legacy", UUID().uuidString.lowercased(), "\(UUID().uuidString)/"] {
            XCTAssertFalse(LabReportFolders.isReportFolder(name), name)
        }
    }
}
