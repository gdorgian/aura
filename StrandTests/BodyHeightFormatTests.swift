import XCTest
@testable import NOOP_Staging

/// Height as Body and Profile show and step it: one helper for both.
@MainActor
final class BodyHeightFormatTests: XCTestCase {
    func testHeightReadsInTheWearersUnits() {
        XCTAssertEqual(NoopBodyFormat.height(178.4, .metric), "178 cm")
        XCTAssertEqual(NoopBodyFormat.height(180.34, .imperial), "5\u{2032} 11\u{2033}", "71 inches")
        XCTAssertEqual(NoopBodyFormat.height(182.88, .imperial), "6\u{2032} 0\u{2033}", "72 inches is six feet")
    }

    func testAStepIsACentimetreOrAnInchWithinTheLimits() {
        XCTAssertEqual(NoopBodyFormat.steppedHeight(178, up: true, .metric), 179)
        XCTAssertEqual(NoopBodyFormat.steppedHeight(178, up: false, .imperial), 178 - 2.54, accuracy: 0.0001)
        XCTAssertEqual(NoopBodyFormat.steppedHeight(230, up: true, .metric), 230)
        XCTAssertEqual(NoopBodyFormat.steppedHeight(121, up: false, .imperial), 120)
    }

    /// The profile form takes height and weight in the wearer's units and saves cm and kg.
    func testTheProfileFormReadsTheWearersUnits() {
        typealias Form = NoopEnergyProfileConfirmation
        XCTAssertEqual(Form.weightKg("80,5", .metric), 80.5)
        XCTAssertEqual(Form.weightKg("180", .imperial)!, 180 / UnitFormatter.poundsPerKilogram, accuracy: 1e-9)
        XCTAssertEqual(Form.heightCm("178", inches: "", .metric), 178)
        XCTAssertEqual(Form.heightCm("5", inches: "10", .imperial)!, 177.8, accuracy: 1e-9)
        XCTAssertEqual(Form.heightCm("6", inches: "", .imperial)!, 182.88, accuracy: 1e-9, "inches may be left empty")
        XCTAssertNil(Form.heightCm("5", inches: "x", .imperial))
        XCTAssertNil(Form.weightKg("", .imperial))
    }
}
