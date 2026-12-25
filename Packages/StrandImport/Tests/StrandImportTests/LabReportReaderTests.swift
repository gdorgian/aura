import XCTest
@testable import StrandImport

final class LabReportReaderTests: XCTestCase {

    private func byKey(_ rows: [String]) -> [String: LabReadCandidate] {
        Dictionary(LabReportReader.read(rows: rows).map { ($0.markerKey, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// A made-up Greek full blood count, as rows. Greek names are given as the text scan might
    /// return them (unreadable), so the short names and the ranges have to carry it.
    func testGreekBloodCount() {
        let rows = [
            "ΓΕΝΙΚΗ ΕΞΕΤΑΣΗ ΑΙΜΑΤΟΣ",
            "Κωδ. Ασθενούς: | 100200 | Ηλικία: 41 ετών | Ημ/νία Έγκρισης Αποτελεσμάτων: 17/03/2026 09:30",
            "Παράμετροι | Ευρεθείσα Τιμή | Τιμές Αναφοράς",
            "ΕΡΥΘΡΑ ΑΙΜΟΣΦΑΙΡΙΑ (RBC) | 5,05 εκατ./μL | 4,50 - 5,50",
            "Αιμοσφαιρίνη (HGB) | 14,9 g/dL | 14,0 - 17,0",
            "Αιματοκρίτης (HCT) | 44,6 % | 42,0 - 54,0",
            "Μέσος Όγκος Ερυθρών (MCV) | 88,3 fL | 76,0 - 96,0",
            "Μέση Πυκνότητα Αιμ/ρίνης (MCH) | 29,5 pg | 27,0 - 33,0",
            "Μέση Περιεκτικότητα Αιμ/ρίνης (MCHC) | 33,4 g/dL | 30,0 - 36,0",
            "Εύρος Κατανομής Ερυθρών (RDW-CV) | 12,6 % | 11,0 - 16,0",
            "ΑΙΜΟΠΕΤΑΛΙΑ (PLT) | 254 χιλ./μL | 140 - 450",
            "Μέσος όγκος αιμοπεταλίων (MPV) | 9,10 fL | 6,00 - 11,00",
            "Αριθμός μεγάλων αιμοπεταλίων (LPLTs)* | 3,4 χιλ./μL | 1,0 - 11,0",
            "ΛΕΥΚΑ ΑΙΜΟΣΦΑΙΡΙΑ (WBC) | 6200/μL | 4000 - 11000",
            "Xoλuμopφo Oυδετ | 55,0% (3410,0/μL) | 42 - 77 (1500 - 7700)",
            "Λeμφoκ | 32,5% (2015,0/μL) | 20 - 44 (1100 - 4000)",
            "Mονoπ | 8,0% (496/μL) | 2,0 - 9,5 (100 - 900)",
            "Xoλuμ Ηωσ | 3,5% (217/μL) | 0,5 - 5,5 (20 - 550)",
            "Xoλuμ Βασ | 1,0% (62/μL) | 0 - 1,0 (0 - 200)",
        ]
        let found = byKey(rows)
        XCTAssertEqual(found["rbc"]?.value, 5.05)
        XCTAssertEqual(found["haemoglobin"]?.value, 14.9)
        XCTAssertEqual(found["haemoglobin"]?.unit, "g/dL")
        XCTAssertEqual(found["haemoglobin"]?.referenceText, "14,0 - 17,0")
        XCTAssertEqual(found["hematocrit"]?.value, 44.6)
        XCTAssertEqual(found["mcv"]?.value, 88.3)
        XCTAssertEqual(found["mch"]?.value, 29.5)
        XCTAssertEqual(found["mchc"]?.value, 33.4)
        XCTAssertEqual(found["rdw"]?.value, 12.6)
        XCTAssertEqual(found["platelets"]?.value, 254)
        XCTAssertEqual(found["mpv"]?.value, 9.1)
        XCTAssertEqual(found["wbc"]?.value, 6200)
        XCTAssertEqual(found["wbc"]?.unit, "/μL")
        XCTAssertEqual(found["custom_lplts"]?.value, 3.4)
        XCTAssertEqual(found["custom_lplts"]?.match, .printed)
        XCTAssertEqual(found["neutrophils_pct"]?.value, 55.0)
        XCTAssertEqual(found["lymphocytes_pct"]?.value, 32.5)
        XCTAssertEqual(found["monocytes_pct"]?.value, 8.0)
        XCTAssertEqual(found["eosinophils_pct"]?.value, 3.5)
        XCTAssertEqual(found["basophils_pct"]?.value, 1.0)
        XCTAssertEqual(found["lymphocytes_pct"]?.match, .range)
        // Nothing from the header: no age, no patient number, no date.
        XCTAssertEqual(found.count, 16)
    }

    /// What the iOS text scan returns for a Greek report: Greek misread as Latin and
    /// Cyrillic, θ read as "0" inside words, µ read as "u".
    func testScanOfAGreekReport() {
        let found = byKey([
            "Méooç Oykoç Epu0póv (MCV) | 88,3 fL | 76,0 - 96,0",
            "Eúpos Katavouńs Epu0póv (RDW-CV) | 12,6 % | 11,0 - 16,0",
            "AEYKA АІМОДФАІРІА (WBC) | 6200/UL | 4000 - 11000",
            "АІМОПЕТАЛІА (PLT) | 254 x2./ML | 140 - 450",
        ])
        XCTAssertEqual(found["mcv"]?.value, 88.3)
        XCTAssertEqual(found["rdw"]?.value, 12.6)
        XCTAssertEqual(found["wbc"]?.unit, "/µL")
        XCTAssertEqual(found["platelets"]?.value, 254)
        XCTAssertEqual(found["platelets"]?.unit, "10^9/L")
        XCTAssertEqual(found.count, 4)
        XCTAssertEqual(byKey(["EPYOPA AIMOZAIPIA (RBC) | 5,05 єкат./uL | 4,50 - 5,50"])["rbc"]?.unit, "10^12/L")
    }

    /// "χιλ./μL" is thousands per µL; read right or misread, it is stored as ×10⁹/L.
    func testARatioNeverLandsOnOneOfItsMarkers() {
        for row in ["BUN/Creatinine ratio | 15 | 10 - 20", "Urea/Creatinine | 15 | 10 - 20", "AST/ALT | 0,9 | 0,7 - 1,4",
                    "Total cholesterol / HDL | 3,5 | 0 - 5", "Albumin Globulin ratio | 1,6 | 1,0 - 2,5",
                    "Harnstoff-Kreatinin-Quotient | 15 | 10 - 20", "Λόγος Χοληστερόλη/HDL | 3,5 | 0 - 5"] {
            let found = LabReportReader.read(rows: [row])
            XCTAssertEqual(found.count, 1, row)
            XCTAssertNil(found.first.flatMap { MarkerCatalog.definition(for: $0.markerKey) }, row)
        }
        let found = byKey(["SGOT/AST | 24 U/L | 0 - 40", "Urea/BUN | 30 mg/dL | 15 - 45", "Creatinine | 0,9 mg/dL | 0,7 - 1,2",
                           "Αιματοκρίτης (ratio) | 0,44 | 0,40 - 0,54"])
        XCTAssertEqual(found["ast"]?.value, 24)
        XCTAssertEqual(found["creatinine"]?.value, 0.9)
        XCTAssertNotNil(found["urea"] ?? found["bun"])
        XCTAssertEqual(found["hematocrit"]?.value, 0.44)
    }

    func testGreekThousandsUnit() {
        let found = byKey([
            "ΑΙΜΟΠΕΤΑΛΙΑ (PLT) | 254 χιλ./μL | 140 - 450",
            "Αριθμός μεγάλων αιμοπεταλίων (LPLTs)* | 3,4 хіл. ML | 1,0 - 11,0",
        ])
        XCTAssertEqual(found["platelets"]?.unit, "10^9/L")
        XCTAssertEqual(found.values.first { $0.markerKey != "platelets" }?.unit, "10^9/L")
        XCTAssertEqual(byKey(["MCV | 88,3 fL | 76,0 - 96,0"])["mcv"]?.unit, "fL")
    }

    /// Many reports print the unit in a column of its own (GitHub issue 12): it belongs to the value before it.
    func testUnitInItsOwnColumn() {
        let found = byKey([
            "Biomarker | Result | Unit",
            "Albumin | 44.5 | g/L",
            "Creatinine | 92 | µmol/L",
            "Lymphocytes (absolute count) | 1.45 | 10⁹/L",
            "Lymphocytes (percentage, calculated) | 35.63 | %",
            "Mean cell volume (MCV) | 94.8 | fL",
            "Alkaline phosphatase (ALP) | 60 | U/L | 30 - 130",
            "White blood cells (WBC) | 4.07 | 109/L | 4.0 - 11.0",
            "Potassium | 5.6 | H | mmol/L | 3.5 - 5.1",
            "eGFR | 90 | mL/min/1.73m² | > 60",
        ])
        XCTAssertEqual(found["albumin"]?.unit, "g/L")
        XCTAssertEqual(found["creatinine"]?.unit, "µmol/L")
        XCTAssertEqual(found["lymphocytes_abs"]?.value, 1.45)
        XCTAssertEqual(found["lymphocytes_abs"]?.unit, "10⁹/L")
        XCTAssertEqual(found["lymphocytes_pct"]?.value, 35.63)
        XCTAssertEqual(found["lymphocytes_pct"]?.unit, "%")
        XCTAssertEqual(found["mcv"]?.unit, "fL")
        XCTAssertEqual(found["alp"]?.unit, "U/L")
        XCTAssertEqual(found["alp"]?.referenceText, "30 - 130")
        XCTAssertEqual(found["wbc"]?.unit, "10^9/L")
        XCTAssertEqual(found["wbc"]?.referenceText, "4.0 - 11.0")
        XCTAssertEqual(found["potassium"]?.unit, "mmol/L")
        XCTAssertEqual(found["potassium"]?.referenceText, "3.5 - 5.1")
        XCTAssertEqual(found["egfr"]?.unit, "mL/min/1.73m²")
        XCTAssertEqual(found["egfr"]?.referenceText, "> 60")
    }

    /// A cell count's unit starts with a number of its own, and a flag or a word is no unit.
    func testCountUnitsAndCellsThatAreNoUnit() {
        XCTAssertEqual(byKey(["WBC 6.1 10^9/L 4.0 - 11.0"])["wbc"]?.unit, "10^9/L")
        XCTAssertEqual(byKey(["RBC | 4.9 x10^12/L | 4.5 - 5.9"])["rbc"]?.unit, "x10^12/L")
        XCTAssertEqual(byKey(["WBC | 6.1 | 10*3/uL | 4.0 - 11.0"])["wbc"]?.unit, "10^3/µL")
        for cell in ["H", "N/A", "Normal", "12/06/2026", "4.0 - 11.0", "109 - 200"] {
            XCTAssertEqual(byKey(["WBC | 6.1 | \(cell)"])["wbc"]?.unit, "", cell)
        }
    }

    func testGreekNamesWhenReadable() {
        let found = byKey([
            "Πολυμορφοπύρηνα Ουδετερόφιλα | 55,0% (3410,0/μL) | 42 - 77 (1500 - 7700)",
            "Λεμφοκύτταρα | 32,5% (2015,0/μL) | 20 - 44 (1100 - 4000)",
        ])
        XCTAssertEqual(found["neutrophils_pct"]?.match, .name)
        XCTAssertEqual(found["lymphocytes_pct"]?.value, 32.5)
    }

    func testOtherLanguagesAndForms() {
        let found = byKey([
            "Hämoglobin 14,2 g/dl 13,5 - 17,5",
            "Créatinine 78 µmol/L 62 - 106",
            "Glucosa 92 mg/dL 70 - 110",
            "LY% 35.1 % 20.0 - 40.0",
            "LY# 2.1 10^9/L 1.0 - 4.0",
            "K 4.4 mmol/L 3.5 - 5.1",
            "Vitamin B12 412 ng/L 200 - 900",
            "MCHC 34 g/dL",
            "Hemoglobina corpuscular media (MCH) 29 pg 27 - 33",
        ])
        XCTAssertEqual(found["haemoglobin"]?.value, 14.2)
        XCTAssertEqual(found["creatinine"]?.value, 78)
        XCTAssertNil(found["fasting_glucose"])
        XCTAssertEqual(found["custom_glucosa"]?.value, 92)
        XCTAssertEqual(found["lymphocytes_pct"]?.value, 35.1)
        XCTAssertEqual(found["lymphocytes_abs"]?.value, 2.1)
        XCTAssertEqual(found["potassium"]?.value, 4.4)
        XCTAssertEqual(found["vitamin_b12"]?.value, 412)
        XCTAssertEqual(found["mchc"]?.value, 34)
        XCTAssertNil(found["mchc"]?.referenceText)
        XCTAssertEqual(found["mch"]?.value, 29)
    }

    func testRowsFromLinesJoinsCellsLeftToRight() {
        let lines = [
            LabTextLine(text: "14,0 - 17,0", minX: 0.7, minY: 0.70, maxY: 0.72),
            LabTextLine(text: "Αιμοσφαιρίνη (HGB)", minX: 0.1, minY: 0.701, maxY: 0.721),
            LabTextLine(text: "14,9 g/dL", minX: 0.5, minY: 0.699, maxY: 0.719),
            LabTextLine(text: "Αιματοκρίτης (HCT)", minX: 0.1, minY: 0.67, maxY: 0.69),
        ]
        XCTAssertEqual(LabReportReader.rows(from: lines),
                       ["Αιμοσφαιρίνη (HGB) | 14,9 g/dL | 14,0 - 17,0", "Αιματοκρίτης (HCT)"])
    }

    func testCatalogKeysAreUniqueAndNamed() {
        let keys = MarkerCatalog.builtIn.map(\.key)
        XCTAssertEqual(keys.count, Set(keys).count)
        for key in MarkerNames.byKey.keys { XCTAssertNotNil(MarkerCatalog.definition(for: key), key) }
    }

    /// What a vision model returns for a report, in the prompt's shape.
    func testAIReplyBecomesRows() throws {
        let reply = """
        Here you go:
        ```json
        {"date":"2026-03-17","rows":[
          {"name":"Haemoglobin","short":"HGB","value":"14.9","unit":"g/dL","range":"14.0 - 17.0"},
          {"name":"Neutrophils","short":"","value":"55.0","unit":"%","range":"42 - 77"},
          {"name":"Neutrophils","short":"","value":"3410.0","unit":"/µL","range":"1500 - 7700"},
          {"name":"Lymphocytes","short":"","value":"32.5","unit":"%","range":"20 - 44"},
          {"name":"Large platelets","short":"LPLTs","value":"3.4","unit":"x10^3/µL","range":"1.0 - 11.0"},
          {"name":"Patient","short":"","value":"","unit":"","range":""}
        ]}
        ```
        """
        let read = try XCTUnwrap(LabReportReader.aiRead(reply))
        XCTAssertEqual(read.day, "2026-03-17")
        XCTAssertEqual(read.rows.count, 5)
        let found = byKey(read.rows)
        XCTAssertEqual(found["haemoglobin"]?.value, 14.9)
        XCTAssertEqual(found["haemoglobin"]?.referenceText, "14.0 - 17.0")
        XCTAssertEqual(found["neutrophils_pct"]?.value, 55.0)
        XCTAssertEqual(found["neutrophils_abs"]?.value, 3410.0)
        XCTAssertEqual(found["lymphocytes_pct"]?.value, 32.5)
        XCTAssertEqual(found["custom_lplts"]?.value, 3.4)
        XCTAssertNil(LabReportReader.aiRead("Sorry, I can't read that."))
        // A bracketed method after a known name stays with that name.
        XCTAssertEqual(byKey(["HbA1c (IFCC) | 36 mmol/mol | 20 - 42"])["hba1c"]?.value, 36)
    }

    /// A report as Svea's model returns it, with made-up values. Before, vitamin D was
    /// dropped, ESR read "1" from "1st hour", and three-band or age-table ranges kept the wrong band.
    func testModelRowsWithBandedRanges() throws {
        let reply = """
        {"date":"2026-03-17","rows":[
          {"name":"25-Hydroxyvitamin D3","short":"","value":"18.6","unit":"ng/mL","range":"Deficiency: < 10; Insufficiency: 10 - 29; Sufficiency: 30 - 100"},
          {"name":"Erythrocyte sedimentation rate (1st hour)","short":"ESR","value":"6","unit":"mm","range":"0 - 15"},
          {"name":"Folic acid","short":"","value":"9.20","unit":"ng/mL","range":"Insufficiency: 0.35 - 3.37; Partial deficiency: 3.38 - 5.38; Normal: > 5.38"},
          {"name":"Sex hormone binding globulin","short":"SHBG","value":"33.1","unit":"nmol/L","range":"< 1 month: 14 - 85; 1 - 12 months: 70 - 250; 1 - 6 years: 50 - 190; 6 - 15 years: 30 - 140; > 15 years: 10 - 80"},
          {"name":"Apolipoprotein B","short":"APO B","value":"88","unit":"mg/dL","range":"Up to 3 years: 25 - 120\\n3 - 15 years: 40 - 120\\n> years: 46 - 164"},
          {"name":"Triglycerides","short":"TGL","value":"92","unit":"mg/dL","range":"< 150: Ideal levels; 150 - 199: Borderline high"},
          {"name":"HDL cholesterol","short":"","value":"52","unit":"mg/dL","range":"> 40; Children - adolescents > 45"}
        ]}
        """
        let read = try XCTUnwrap(LabReportReader.aiRead(reply))
        let found = byKey(read.rows)
        XCTAssertEqual(found["vitamin_d"]?.value, 18.6)
        XCTAssertEqual(found["vitamin_d"]?.unit, "ng/mL")
        XCTAssertEqual(found["vitamin_d"]?.referenceText, "Deficiency: < 10 · Insufficiency: 10 - 29 · Sufficiency: 30 - 100")
        XCTAssertEqual(found["esr"]?.value, 6)
        XCTAssertEqual(found["esr"]?.unit, "mm")
        XCTAssertEqual(found["folate"]?.referenceText, "Insufficiency: 0.35 - 3.37 · Partial deficiency: 3.38 - 5.38 · Normal: > 5.38")
        XCTAssertEqual(found["shbg"]?.value, 33.1)
        XCTAssertEqual(found["shbg"]?.referenceText, "10 - 80")
        XCTAssertEqual(found["custom_apob"]?.referenceText ?? found["apob"]?.referenceText, "46 - 164")
        XCTAssertEqual(found["triglycerides"]?.referenceText, "< 150")
        XCTAssertEqual(found["hdl"]?.referenceText, "> 40")
    }

    /// Vitamin D and ESR printed in Greek, when the text is readable (a text PDF). The phone's own
    /// scan has no Greek and returns look-alike Latin letters for these names, so it cannot match them.
    func testScannedVitaminDAndESR() {
        let found = byKey([
            "Ταχύτητα Καθίζησης Ερυθρών 1η ώρα | 6 mm | 0 - 15",
            "25-Υδροξυβιταμίνη D3 | 18,6 ng/mL | Επάρκεια: 30 - 100",
        ])
        XCTAssertEqual(found["esr"]?.value, 6)
        XCTAssertEqual(found["esr"]?.unit, "mm")
        XCTAssertEqual(found["vitamin_d"]?.value, 18.6)
    }
}

final class LabWordReaderTests: XCTestCase {
    func testUrineWordsAreRead() {
        let rows = [
            "Χρώμα | Κίτρινο",
            "Διαύγεια | Διαυγές",
            "Γλυκόζη ούρων | Αρνητικό | Αρνητικό",
            "Protein | Trace",
            "Leukocytes | ++",
            "Haemoglobin | 14,9 g/dL | 14,0 - 17,0",
            "Report date | 17/03/2026",
        ]
        let words = LabReportReader.readWords(rows: rows)
        XCTAssertEqual(words.map(\.word), ["Κίτρινο", "Διαυγές", "Αρνητικό", "Trace", "++"])
        XCTAssertEqual(words[2].displayName, "Γλυκόζη ούρων")
        XCTAssertEqual(words[2].referenceText, "Αρνητικό")
        XCTAssertEqual(words[3].markerKey, "custom_protein")
    }

    func testRowsANumericReadUsedAreSkipped() {
        XCTAssertTrue(LabReportReader.readWords(rows: ["Nitrite | Negative"], skipping: [0]).isEmpty)
    }
}

final class LabWordReaderSpacedTests: XCTestCase {
    func testPDFTextRowsWithoutColumnMarks() {
        let words = LabReportReader.readWords(rows: [
            "Colour Yellow", "Protein   Negative   Negative", "Γλυκόζη ούρων Αρνητικό", "Haemoglobin 14.2 g/dL",
        ])
        XCTAssertEqual(words.map(\.displayName), ["Colour", "Protein", "Γλυκόζη ούρων"])
        XCTAssertEqual(words.map(\.word), ["Yellow", "Negative", "Αρνητικό"])
        XCTAssertEqual(words[1].referenceText, "Negative")
    }
}
