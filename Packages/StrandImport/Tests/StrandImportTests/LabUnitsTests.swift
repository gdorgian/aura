import XCTest
@testable import StrandImport

final class LabUnitsTests: XCTestCase {
    private func assert(_ value: Double, _ from: String, _ to: String, _ key: String, _ expected: Double?,
                        line: UInt = #line) {
        let got = LabUnits.convert(value, from: from, to: to, key: key)
        guard let expected else { return XCTAssertNil(got, line: line) }
        XCTAssertEqual(got ?? .nan, expected, accuracy: abs(expected) * 0.005, line: line)
    }

    func testConversions() {
        assert(18.6, "ng/mL", "nmol/L", "vitamin_d", 46.4)
        assert(75, "nmol/L", "ng/mL", "vitamin_d", 30.0)
        assert(90, "mg/dL", "mmol/L", "fasting_glucose", 5.0)
        assert(200, "mg/dL", "mmol/L", "total_cholesterol", 5.17)
        assert(150, "mg/dL", "mmol/L", "triglycerides", 1.69)
        assert(1.0, "mg/dL", "µmol/L", "creatinine", 88.4)
        assert(14.9, "g/dL", "g/L", "haemoglobin", 149)
        assert(310, "ng/mL", "µg/L", "ferritin", 310)
        assert(5.4, "%", "mmol/mol", "hba1c", 35.5)
        assert(2.1, "mIU/L", "µIU/mL", "tsh", 2.1)
        assert(2.1, "mIU/L", "MIU/L", "tsh", nil)
        assert(90, "mg/dL", "mmol/L", "unknown_marker", nil)
        assert(5, "%", "g/L", "rdw", nil)
    }
}
