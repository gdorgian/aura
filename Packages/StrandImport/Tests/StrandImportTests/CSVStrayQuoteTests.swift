import XCTest
@testable import StrandImport

/// A quote inside an unquoted field is a literal: FitNotes writes an inch mark in an exercise name as it is.
final class CSVStrayQuoteTests: XCTestCase {
    func testAnInchMarkDoesNotSwallowTheRowsAfterIt() {
        let text = "Date,Exercise,Weight\n2026-12-01,Incline 30\" press,40\n2026-12-01,Row,50\n2026-12-02,Squat,80\n"
        let records = CSVTable.parseRecords(text)
        XCTAssertEqual(records.count, 4)
        XCTAssertEqual(records[1], ["2026-12-01", "Incline 30\" press", "40"])
        XCTAssertEqual(records[3], ["2026-12-02", "Squat", "80"])
    }

    func testQuotedFieldsStillHoldCommasAndEscapedQuotes() {
        let records = CSVTable.parseRecords("a,\"b, \"\"c\"\"\",d\n")
        XCTAssertEqual(records.first, ["a", "b, \"c\"", "d"])
    }
}
