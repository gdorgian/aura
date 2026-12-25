import XCTest
@testable import ScaleProtocol

final class S400FormulaTests: XCTestCase {
    func testWithoutAFitThePublishedEquationsGiveTheComposition() throws {
        let i = S400Inputs(age: 30, male: true, heightCm: 180, weightKg: 80, lowOhm: 450, highOhm: 410)
        XCTAssertFalse(S400XiaomiFit.isInstalled)
        XCTAssertNil(S400XiaomiFit.compute(i))
        XCTAssertNotNil(try XCTUnwrap(S400PublishedFormulas.compute(i)).bodyFatPercent)
    }
}
