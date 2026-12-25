import XCTest
@testable import WhoopProtocol

/// Device-family-aware skin-temp raw→°C conversion (#938, gdorgian/aura#6).
///
/// The stored `skin_temp_raw` is on DIFFERENT scales per family: hundredths of a degree on the 5/MG v18
/// (@73), tenths on the WHOOP 4.0 v24 (@76). Builds before the @76 fix stored the 4.0's @72, which is not a
/// temperature; such a row converts to nil. These tests pin the scales so a regression that unifies them
/// fails loudly.
final class SkinTempConversionTests: XCTestCase {

    // MARK: - WHOOP 5/MG (unchanged: raw/100 centidegrees)

    /// The proven 5/MG scale: the real Whoop5HistoricalTests captures read worn 3057 = 30.6 °C and
    /// off-wrist 2247 = 22.5 °C — physically right on both ends. This must NOT change.
    func testWhoop5IsUnchangedCentidegrees() throws {
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 3057, family: .whoop5)), 30.57, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 2247, family: .whoop5)), 22.47, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 3400, family: .whoop5)), 34.0, accuracy: 1e-9)
    }

    // MARK: - WHOOP 4.0 v24 (@76, tenths)

    /// @76 is tenths of a degree: a worn night reads 33.5-34.3 °C, the real worn fixture record 29.7 °C.
    func testWhoop4IsTenths() throws {
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 341, family: .whoop4)), 34.1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 297, family: .whoop4)), 29.7, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: Whoop4SkinTemp.maxTenths, family: .whoop4)), 45.0,
                       accuracy: 1e-9)
    }

    /// A 4.0 row stored before the @76 fix holds @72 (no-contact floor ~509, worn ~550-2040 on two straps):
    /// it is no temperature and converts to nil, never to a plausible-looking number.
    func testWhoop4PreFixRowIsNil() {
        for raw in [451, 509, 826, 1290, 2047] {
            XCTAssertTrue(Whoop4SkinTemp.isPreFixRow(raw))
            XCTAssertNil(skinTempCelsius(raw: raw, family: .whoop4), "pre-fix 4.0 raw \(raw)")
        }
        XCTAssertFalse(Whoop4SkinTemp.isPreFixRow(Whoop4SkinTemp.maxTenths))
    }

    /// The same stored value reads on different scales per family.
    func testWhoop4AndWhoop5DifferForTheSameRaw() throws {
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 340, family: .whoop4)), 34.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(skinTempCelsius(raw: 340, family: .whoop5)), 3.4, accuracy: 1e-9)
    }
}
