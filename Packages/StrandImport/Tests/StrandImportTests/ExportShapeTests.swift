import XCTest
@testable import StrandImport

/// A file's layout goes to a tester's message: names and counts, never a value from it.
final class ExportShapeTests: XCTestCase {
    func testCsvGivesColumnsAndRowCountButNoValues() {
        let data = Data("date;resting_hr;hrv\n2026-11-01;54;71\n2026-11-02;55;69\n".utf8)
        let lines = ExportShape.entry("Samsung/heart.csv", size: data.count, sample: data).joined(separator: "\n")
        XCTAssertTrue(lines.contains("date | resting_hr | hrv"), lines)
        XCTAssertTrue(lines.contains("rows: 2"), lines)
        XCTAssertFalse(lines.contains("2026-11-01") || lines.contains("71"), "no value leaves the phone")
    }

    func testTheFileIsNamedAsTheWearerChoseIt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).csv")
        try Data("a,b\n1,2\n".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let text = ExportShape.describe(url, name: "polar-export.csv")
        XCTAssertTrue(text.contains("polar-export.csv"), text)
        XCTAssertFalse(text.contains("import-"), text)
    }

    func testJsonGivesKeysAndArrayLengthsButNoValues() {
        let data = Data(#"{"sleep":[{"score":88,"start":"2026-11-01T23:00"}],"user":{"age":41}}"#.utf8)
        let lines = ExportShape.entry("export.json", size: data.count, sample: data).joined(separator: "\n")
        XCTAssertTrue(lines.contains("keys sleep, user"), lines)
        XCTAssertTrue(lines.contains("sleep: 1 items"), lines)
        XCTAssertTrue(lines.contains("sleep[0]: keys score, start"), lines)
        XCTAssertFalse(lines.contains("88") || lines.contains("41"), lines)
    }

    func testXmlGivesElementNamesAndCounts() {
        let data = Data("<HealthData><Record type=\"x\" value=\"60\"/><Record type=\"y\" value=\"61\"/></HealthData>".utf8)
        let lines = ExportShape.entry("export.xml", size: data.count, sample: data).joined(separator: "\n")
        XCTAssertTrue(lines.contains("<Record> × 2"), lines)
        XCTAssertFalse(lines.contains("60"), lines)
    }
}
