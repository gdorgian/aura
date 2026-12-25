import XCTest
@testable import StrandAnalytics

final class PhenoAgeTests: XCTestCase {
    /// The open Phenotypic Age Calculator (kristinsainani.github.io) gives 38.6 years for these values
    /// (albumin 4.3 g/dL, creatinine 0.9 mg/dL, glucose 90 mg/dL, CRP 1.5 mg/L, age 45), checked 23 Nov 2026.
    /// It rounds the phosphatase weight to 0.0019; the paper's 0.00188 moves the answer by about 0.1 year.
    func testMatchesReferenceCalculator() throws {
        let inputs = PhenoAge.Inputs(albuminGL: 43, creatinineUmolL: 0.9 * 88.4, glucoseMmolL: 90 / 18,
                                     crpMgDL: 0.15, lymphocytePct: 30, mcvFL: 90, rdwPct: 13,
                                     alkalinePhosphataseUL: 70, wbcThousandPerUL: 6, ageYears: 45)
        let age = try XCTUnwrap(PhenoAge.years(inputs))
        XCTAssertEqual(age, 38.6, accuracy: 0.3)
    }

    func testWorseMarkersAgeYouAndCRPMustBePositive() throws {
        var x = PhenoAge.Inputs(albuminGL: 43, creatinineUmolL: 80, glucoseMmolL: 5, crpMgDL: 0.15,
                                lymphocytePct: 30, mcvFL: 90, rdwPct: 13, alkalinePhosphataseUL: 70,
                                wbcThousandPerUL: 6, ageYears: 45)
        let base = try XCTUnwrap(PhenoAge.years(x))
        x.rdwPct = 16
        XCTAssertGreaterThan(try XCTUnwrap(PhenoAge.years(x)), base + 3)
        x.crpMgDL = 0
        XCTAssertNil(PhenoAge.years(x))
    }
}
