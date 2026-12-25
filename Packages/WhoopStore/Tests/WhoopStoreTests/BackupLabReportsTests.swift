import XCTest
@testable import WhoopStore

final class BackupLabReportsTests: XCTestCase {
    func testAcceptsAPageTheAppWrites() {
        let page = BackupLabReports.page(forEntry: "lab-reports/2026-11-23/1795548275417.jpg")
        XCTAssertEqual(page?.day, "2026-11-23")
        XCTAssertEqual(page?.name, "1795548275417.jpg")
        XCTAssertNil(page?.report, "a backup from before 12.3.1: one folder per date")
    }

    /// B05: one folder per report inside its date's folder, with the list of its own results.
    func testAcceptsAReportsOwnFolder() {
        let id = UUID().uuidString
        let page = BackupLabReports.page(forEntry: "lab-reports/2026-11-23/\(id)/1795548275417.jpg")
        XCTAssertEqual(page?.day, "2026-11-23")
        XCTAssertEqual(page?.report, id)
        XCTAssertEqual(page?.name, "1795548275417.jpg")
        XCTAssertEqual(BackupLabReports.page(forEntry: "lab-reports/2026-11-23/\(id)/markers.json")?.name, "markers.json")
        XCTAssertEqual(BackupLabReports.page(forEntry: "lab-reports/2026-11-23/legacy/info.json")?.report, "legacy")
    }

    func testOnUntilTheWearerTurnsItOff() throws {
        let name = "lab-reports-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(BackupLabReports.isIncluded(defaults))
        defaults.set(false, forKey: BackupLabReports.optInKey)
        XCTAssertFalse(BackupLabReports.isIncluded(defaults))
    }

    func testAcceptsADocumentReportsInfo() {
        XCTAssertEqual(BackupLabReports.page(forEntry: "lab-reports/2026-11-23/info.json")?.name, "info.json")
        XCTAssertNil(BackupLabReports.page(forEntry: "lab-reports/2026-11-23/other.json"))
    }

    /// B19: a report typed in by hand has no page, only this mark; without it the report leaves Reports.
    func testAcceptsTheMarkOfATypedReport() {
        XCTAssertEqual(BackupLabReports.page(forEntry: "lab-reports/2026-11-23/typed")?.name, "typed")
        XCTAssertNil(BackupLabReports.page(forEntry: "lab-reports/2026-11-23/typed.txt"))
    }

    func testRejectsEntriesThatCouldReachOtherFiles() {
        for path in [
            "lab-reports/../whoop.sqlite",
            "lab-reports/2026-11-23/../../x.jpg",
            "lab-reports/2026-11-23/a.jpg",
            "lab-reports/2026-11-23/.jpg",
            "lab-reports/23-11-2026/1.jpg",
            "lab-reports/2026-11-23/1.png",
            "lab-reports/1.jpg",
            "progress-photos/2026-11-23/1.jpg",
            "lab-reports/2026-11-23/x/1.jpg",
            "lab-reports/2026-11-23/../1.jpg",
            "lab-reports/2026-11-23/legacy/../1.jpg",
            "lab-reports/2026-11-23/legacy/x/1.jpg",
            "lab-reports/2026-11-23/\(UUID().uuidString.lowercased())/1.jpg",
            "lab-reports/2026-11-23/\(UUID().uuidString)/other.json",
        ] {
            XCTAssertNil(BackupLabReports.page(forEntry: path), path)
        }
    }
}
