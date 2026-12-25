import XCTest
import StrandAnalytics
import WhoopStore
import StrandImport
@testable import NOOP_Staging

/// Blood age and Svea's Lab Book read (audit 19 Dec 2026, finding 02): one unit rule for every marker,
/// and results reach Svea as printed.
@MainActor
final class LabUnitAccuracyTests: XCTestCase {
    private let panel: [String: (Double, String)] = [
        "albumin": (43, "g/L"), "fasting_glucose": (5, "mmol/L"), "crp": (1, "mg/L"),
        "lymphocytes_pct": (30, "%"), "mcv": (90, "fL"), "rdw": (13, "%"), "alp": (70, "U/L"), "wbc": (6, "K/µL"),
    ]

    private func years(creatinine: Double, unit: String) -> Double? {
        var values: [String: Double] = [:]
        for (key, reading) in panel { values[key] = NoopBloodAge.convert(key: key, value: reading.0, unit: reading.1) }
        values["creatinine"] = NoopBloodAge.convert(key: "creatinine", value: creatinine, unit: unit)
        return NoopBloodAge.inputs(values, age: 45).flatMap(PhenoAge.years)
    }

    /// A02.1: creatinine as 88.4 µmol/L, 0.0884 mmol/L or 1 mg/dL is the same result and the same age.
    func testEquivalentUnitsGiveTheSameAge() throws {
        let micro = try XCTUnwrap(NoopBloodAge.convert(key: "creatinine", value: 88.4, unit: "µmol/L"))
        let milli = try XCTUnwrap(NoopBloodAge.convert(key: "creatinine", value: 0.0884, unit: "mmol/L"))
        let mass = try XCTUnwrap(NoopBloodAge.convert(key: "creatinine", value: 1, unit: "mg/dL"))
        XCTAssertEqual(milli, micro, accuracy: 0.01)
        XCTAssertEqual(mass, micro, accuracy: 0.1)
        let a = try XCTUnwrap(years(creatinine: 88.4, unit: "µmol/L"))
        let b = try XCTUnwrap(years(creatinine: 0.0884, unit: "mmol/L"))
        let c = try XCTUnwrap(years(creatinine: 1, unit: "mg/dL"))
        XCTAssertEqual(a, b, accuracy: 0.01)
        XCTAssertEqual(a, c, accuracy: 0.05)
    }

    /// An unsupported unit, or none, gives no value instead of a guess.
    func testAnUnsupportedUnitGivesNoValue() {
        XCTAssertNil(NoopBloodAge.convert(key: "creatinine", value: 1, unit: ""))
        XCTAssertNil(NoopBloodAge.convert(key: "creatinine", value: 1, unit: "mg"))
        XCTAssertNil(NoopBloodAge.convert(key: "fasting_glucose", value: 95, unit: ""))
        XCTAssertNil(NoopBloodAge.convert(key: "albumin", value: 4.3, unit: "mmol/L"))
        XCTAssertNil(years(creatinine: 1, unit: "mg"))
        XCTAssertEqual(NoopBloodAge.convert(key: "albumin", value: 4.3, unit: "g/dL") ?? 0, 43, accuracy: 1e-9)
        XCTAssertEqual(NoopBloodAge.convert(key: "wbc", value: 4800, unit: "/µL") ?? 0, 4.8, accuracy: 1e-9)
        XCTAssertEqual(NoopBloodAge.convert(key: "crp", value: 1, unit: "mg/L") ?? 0, 0.1, accuracy: 1e-9)
    }

    private func row(_ key: String, _ value: Double, _ unit: String, day: String, valueText: String? = nil) -> LabMarkerRow {
        LabMarkerRow(id: "\(key)-\(day)", deviceId: "d", markerKey: key, category: LabMarkerCategory.bloodPanel.rawValue,
                     day: day, takenAt: LabBookFormat.noonEpoch(day), value: value, valueText: valueText, unit: unit,
                     source: "manual", note: nil, referenceText: nil)
    }

    private let now = Date(timeIntervalSince1970: 1_797_768_000)   // 2026-12-20 12:00 UTC

    /// A02.2: Svea gets each result as printed: 5.7 % and 6.4 % stay apart, 0.0884 mmol/L is not 0.
    func testSveaGetsResultsAsPrinted() {
        let text = AICoachEngine.labBookLines(rows: [
            row("hba1c", 5.7, "%", day: "2026-12-01"), row("custom_hba1c_b", 6.4, "%", day: "2026-12-01"),
            row("creatinine", 0.0884, "mmol/L", day: "2026-12-01"), row("custom_creatinine_b", 1.49, "mg/dL", day: "2026-12-01"),
        ], days: 90, now: now)
        XCTAssertTrue(text.contains("5.7 %"), text)
        XCTAssertTrue(text.contains("6.4 %"), text)
        XCTAssertTrue(text.contains("0.0884 mmol/L"), text)
        XCTAssertTrue(text.contains("1.49 mg/dL"), text)
    }

    /// A02.3: a 90-day read leaves a 120-day-old result out of the window and labels it with its date.
    func testSveaKeepsOldResultsOutOfTheWindow() {
        let text = AICoachEngine.labBookLines(rows: [
            row("ferritin", 80, "µg/L", day: "2026-08-22"),
            row("ferritin", 60, "µg/L", day: "2026-08-20"),
            row("vitamin_d", 70, "nmol/L", day: "2026-12-01"),
        ], days: 90, now: now)
        let parts = text.components(separatedBy: "OLDER")
        XCTAssertEqual(parts.count, 2, text)
        XCTAssertTrue(parts[0].contains("Vitamin D"))
        XCTAssertFalse(parts[0].contains("Ferritin"))
        XCTAssertTrue(parts[1].contains("Ferritin: 80 µg/L (2026-08-22)"), text)
    }

    /// A result printed as a limit reaches Svea as the limit.
    func testSveaGetsALimitAsALimit() {
        let text = AICoachEngine.labBookLines(rows: [row("crp", 0.6, "mg/L", day: "2026-12-01", valueText: "<0.6")],
                                              days: 90, now: now)
        XCTAssertTrue(text.contains("<0.6 mg/L"), text)
    }

    /// The Lab Book list shows a result at the precision it was printed: HbA1c 5.7, not 6.
    func testTheLabBookShowsStoredPrecision() {
        let hba1c = NoopLabMarkerState(key: "hba1c", displayName: "HbA1c", canonicalUnit: "%", decimals: 0,
                                       history: [NoopLabReading(row: row("hba1c", 5.7, "%", day: "2026-12-01"), value: 5.7)])
        XCTAssertEqual(hba1c.valueText, 5.7.formatted(.number.precision(.fractionLength(0...4))))
        let creatinine = NoopLabReading(row: row("creatinine", 0.0884, "mmol/L", day: "2026-12-01"), value: 0.0884)
        XCTAssertEqual(creatinine.displayValue, 0.0884.formatted(.number.precision(.fractionLength(0...4))))
        XCTAssertNotEqual(hba1c.valueText, 6.formatted())
    }
}
