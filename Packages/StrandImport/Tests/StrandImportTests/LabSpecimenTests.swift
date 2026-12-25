import XCTest
@testable import StrandImport

/// Rows of a urine section never become blood results, and rows of an unclear sample are left out.
final class LabSpecimenTests: XCTestCase {
    private func values(_ page: LabPageRead) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: page.results.map { ($0.markerKey, $0.value) })
    }

    func testRowsUnderAUrineHeadingAreUrine() {
        let page = LabReportReader.readPage(rows: [
            "HAEMATOLOGY", "Haemoglobin | 14.9 g/dL | 14.0 - 17.0",
            "URINALYSIS", "Test | Result | Reference range",
            "Colour | Yellow", "Protein | Trace", "Albumin | 12 mg/L | < 20", "Creatinine | 90 mg/dL | 20 - 300",
            "Microscopic examination", "White blood cells | 3 /HPF | 0 - 5", "Glucose | 5 mg/dL | 0 - 15",
            "SERUM CHEMISTRY", "Creatinine | 0.9 mg/dL | 0.7 - 1.2", "Albumin | 43 g/L | 35 - 52",
        ])
        XCTAssertEqual(values(page), [
            "haemoglobin": 14.9, "custom_urine_albumin": 12, "custom_urine_creatinine": 90,
            "custom_urine_white_blood_cells": 3, "custom_urine_glucose": 5, "creatinine": 0.9, "albumin": 43,
        ])
        XCTAssertEqual(page.words.map(\.markerKey), ["custom_colour", "custom_urine_protein"])
        XCTAssertEqual(page.results.filter(\.inUrineSection).count, 4)
        XCTAssertFalse(page.results.contains { $0.asksFasting })
        XCTAssertEqual(page.leftOut, 0)
        XCTAssertEqual(page.nextPage, .blood)
    }

    func testUrineHeadingsInTheReadersLanguages() {
        for heading in ["ΓΕΝΙΚΗ ΕΞΕΤΑΣΗ ΟΥΡΩΝ", "ΓENIKH EΞETAΣH OYPΩN", "Urinstatus", "Harnanalyse", "Examen d'urines",
                        "Sedimento urinario", "Análisis de orina", "Esame delle urine", "Общий анализ мочи", "Urine, 24h"] {
            let page = LabReportReader.readPage(rows: [heading, "Albumin | 12 mg/L | < 20"])
            XCTAssertEqual(values(page), ["custom_urine_albumin": 12], heading)
        }
    }

    /// Urea and uric acid carry a look-alike word in several languages and are blood tests.
    func testUreaAndUricAcidStayBlood() {
        let page = LabReportReader.readPage(rows: [
            "Harnstoff | 32 mg/dL | 17 - 43", "Harnsäure | 5.1 mg/dL | 3.4 - 7.0", "Albumin | 43 g/L | 35 - 52",
        ])
        XCTAssertEqual(values(page), ["urea": 32, "uric_acid": 5.1, "albumin": 43])
    }

    func testAnUnknownHeadingAfterUrineLeavesRowsOutUntilAClearOne() {
        let page = LabReportReader.readPage(rows: [
            "Urinalysis", "Albumin | 12 mg/L | < 20",
            "Biochemistry", "Albumin | 43 g/L | 35 - 52", "Potassium | 4.4 mmol/L | 3.5 - 5.1", "Protein | Negative",
            "Thyroid function", "TSH | 2.1 mIU/L | 0.4 - 4.0",
        ])
        XCTAssertEqual(values(page), ["custom_urine_albumin": 12, "tsh": 2.1])
        XCTAssertTrue(page.words.isEmpty)
        XCTAssertEqual(page.leftOut, 3)
    }

    func testAHeadingNamingBothSamplesIsUnclear() {
        let page = LabReportReader.readPage(rows: ["Serum and urine", "Albumin | 43 g/L | 35 - 52"])
        XCTAssertTrue(page.results.isEmpty)
        XCTAssertEqual(page.leftOut, 1)
    }

    /// The heading could not be read, but only urine has a specific gravity.
    func testAUrineTestWithoutAUrineHeadingMakesTheNextRowsUnclear() {
        let page = LabReportReader.readPage(rows: [
            "Haemoglobin | 14.9 g/dL | 14.0 - 17.0", "Specific gravity | 1.015 | 1.005 - 1.030",
            "Albumin | 12 mg/L | < 20",
        ])
        XCTAssertEqual(values(page), ["haemoglobin": 14.9, "custom_specific_gravity": 1.015])
        XCTAssertEqual(page.leftOut, 1)
    }

    func testAPageAfterAUrinePageStartsUnclear() {
        let first = LabReportReader.readPage(rows: ["Urinalysis", "Albumin | 12 mg/L | < 20"])
        XCTAssertEqual(first.nextPage, .unclear)
        let next = LabReportReader.readPage(rows: ["Glucose | 5 mg/dL | 0 - 15", "Haematology", "WBC | 6.1 10^9/L | 4 - 11"],
                                            startingIn: first.nextPage)
        XCTAssertEqual(values(next), ["wbc": 6.1])
        XCTAssertEqual(next.leftOut, 1)
        XCTAssertEqual(next.nextPage, .blood)
    }

    func testAnAIReadCarriesTheSampleOfEachRow() throws {
        let reply = """
        {"date":"","rows":[
          {"name":"Albumin","short":"ALB","value":"43","unit":"g/L","range":"35 - 52","specimen":"blood"},
          {"name":"Albumin","short":"","value":"12","unit":"mg/L","range":"< 20","specimen":"urine"},
          {"name":"Glucose","short":"","value":"5","unit":"mg/dL","range":"0 - 15"}
        ]}
        """
        let read = try XCTUnwrap(LabReportReader.aiRead(reply))
        let page = LabReportReader.readPage(rows: read.rows, specimens: read.specimens)
        XCTAssertEqual(values(page), ["albumin": 43, "custom_urine_albumin": 12])
        XCTAssertEqual(page.leftOut, 1)
    }

    /// A urine label whose short name in brackets is a blood marker's still says urine.
    func testAUrineLabelWithAShortName() {
        let page = LabReportReader.readPage(rows: ["Urine creatinine (CREA) | 90 mg/dL | 20 - 300"])
        XCTAssertEqual(values(page), ["custom_urine_crea": 90])
    }

    /// A blood marker's short name inside a urine finding is still a urine finding.
    func testUrineFindingsThatCarryABloodName() throws {
        let rows = ["WBC casts | 0 /LPF | 0 - 1", "RBC casts | 1 /LPF | 0 - 1"]
        let expected = ["custom_urine_wbc_casts": 0.0, "custom_urine_rbc_casts": 1]
        XCTAssertEqual(values(LabReportReader.readPage(rows: ["URINALYSIS"] + rows)), expected)
        XCTAssertEqual(values(LabReportReader.readPage(rows: rows)), expected)
        XCTAssertEqual(values(LabReportReader.readPage(rows: rows, specimens: [.urine, .urine])), expected)
        for row in ["Albumin/Creatinine ratio | 12 mg/g | 0 - 30", "Albumin to creatinine ratio | 12 mg/g | 0 - 30", "Albumin Creatinine Ratio | 12 mg/g | 0 - 30", "Microalbumin | 12 mg/L | 0 - 20", "Protein/creatinine | 12 mg/g | 0 - 150"] {
            let page = LabReportReader.readPage(rows: [row])
            XCTAssertEqual(page.results.count, 1, row)
            XCTAssertTrue(page.results.allSatisfy { $0.markerKey.hasPrefix("custom_") }, row)
        }
    }

    /// A finding or a note inside a urine section is not a blood heading, whatever words it uses.
    func testAUrineSectionDoesNotTurnIntoBloodOnAFinding() {
        for row in ["Lipid droplets | not observed", "Lipid droplets", "Plasma cells | none seen", "Serum sample not received", "Serum: not received",
                    "White blood count", "Traces of blood", "Ίχνη αίματος", "Restos de sangre", "Tracce di sangue"] {
            let page = LabReportReader.readPage(rows: ["Urinalysis", row, "White blood cells | 3 /HPF | 0 - 5", "Creatinine | 90 mg/dL | 20 - 300"])
            XCTAssertTrue(page.results.allSatisfy { $0.markerKey.hasPrefix("custom_urine_") }, "\(row): \(values(page))")
        }
    }

    func testClearBloodTitlesEndAUrineSection() {
        for title in ["Haematology", "Hematology | Result | Units", "Full blood count", "SERUM", "Lipid profile", "Thyroid function tests",
                      "ΓΕΝΙΚΗ ΕΞΕΤΑΣΗ ΑΙΜΑΤΟΣ", "Αιματολογικός έλεγχος", "Blutbild", "Hématologie", "Análisis de sangre", "Esami del sangue",
                      "Общий анализ крови"] {
            let page = LabReportReader.readPage(rows: ["Urinalysis", title, "Creatinine | 0.9 mg/dL | 0.7 - 1.2"])
            XCTAssertEqual(values(page), ["creatinine": 0.9], title)
        }
    }

    /// "Densidad" is a urine test on its own, and part of a cholesterol's name.
    func testSpanishCholesterolDoesNotLookLikeUrine() {
        let page = LabReportReader.readPage(rows: ["Colesterol de alta densidad (HDL) | 52 mg/dL | 40 - 60", "Creatinina | 0.9 mg/dL | 0.7 - 1.2"])
        XCTAssertEqual(values(page), ["hdl": 52, "creatinine": 0.9])
        XCTAssertEqual(page.leftOut, 0)
        XCTAssertEqual(LabReportReader.readPage(rows: ["Densidad | 1.015 | 1.005 - 1.030"]).nextPage, .unclear)
    }
}
