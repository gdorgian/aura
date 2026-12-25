import XCTest
import StrandImport
@testable import NOOP_Staging

/// Runs the real on-device text scan and the report reader on a lab report photo. Skipped unless
/// `LAB_PHOTO` names an image (pass `TEST_RUNNER_LAB_PHOTO=<path>` to xcodebuild). No photo is kept in
/// the repository: lab reports carry personal details.
final class LabPhotoReadTests: XCTestCase {
    func testReadsAReportPhoto() async throws {
        guard let path = ProcessInfo.processInfo.environment["LAB_PHOTO"] else {
            throw XCTSkip("Set LAB_PHOTO to a report image to run this.")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let lines = try await LabReportImageTextExtractor.observations(from: data)
        let textLines = lines.map {
            LabTextLine(text: $0.text, minX: $0.boundingBox.minX, minY: $0.boundingBox.minY, maxY: $0.boundingBox.maxY)
        }
        let rows = LabReportReader.groupedRows(from: textLines).map(\.text)
        let found = LabReportReader.read(rows: rows)
        for row in rows { print("ROW", row) }
        for candidate in found {
            print("FOUND", candidate.markerKey, candidate.valueText, candidate.unit, candidate.referenceText ?? "-", candidate.match.rawValue)
        }
        XCTAssertGreaterThanOrEqual(found.count, 10)
    }
}
