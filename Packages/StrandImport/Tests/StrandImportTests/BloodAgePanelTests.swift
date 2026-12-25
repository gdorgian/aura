import XCTest
import StrandImport
import WhoopStore

/// Blood age's one rule for which results count: the number, the missing list and the result all read it.
final class BloodAgePanelTests: XCTestCase {
    private typealias Reading = BloodAgePanel.Reading

    private func panel(day: String, without: Set<String> = [], unitless: Set<String> = []) -> [String: [Reading]] {
        let all: [(String, Double, String)] = [
            ("albumin", 43, "g/L"), ("creatinine", 88.4, "µmol/L"), ("fasting_glucose", 5, "mmol/L"), ("crp", 1, "mg/L"),
            ("lymphocytes_pct", 30, "%"), ("mcv", 90, "fL"), ("rdw", 13, "%"), ("alp", 70, "U/L"), ("wbc", 6, "K/µL"),
        ]
        return Dictionary(uniqueKeysWithValues: all.filter { !without.contains($0.0) }.map {
            ($0.0, [Reading(day: day, value: $0.1, unit: unitless.contains($0.0) ? "" : $0.2)])
        })
    }

    /// The reported fault: six of nine recorded, but the newest day held one usable result, so the page said
    /// 6 of 9 beside a list of eight missing.
    func testTheCountAndTheMissingListAgree() {
        var readings = panel(day: "2026-10-01", without: ["albumin", "alp", "creatinine"], unitless: ["wbc"])
        readings["crp"]?.append(Reading(day: "2026-11-15", value: 2, unit: "mg/L"))
        XCTAssertEqual(readings.count, 6)
        let draw = BloodAgePanel.fullest(readings)
        XCTAssertEqual(draw.day, "2026-10-01")
        XCTAssertEqual(draw.values.count, 5)
        XCTAssertEqual(draw.values.count + draw.gaps.count, BloodAgePanel.keys.count)
        XCTAssertEqual(draw.gaps, [.init(key: "albumin", reason: .absent), .init(key: "creatinine", reason: .absent),
                                   .init(key: "alp", reason: .absent), .init(key: "wbc", reason: .unit)])
    }

    func testAResultFromAnotherDayIsNamedWithItsDay() {
        var readings = panel(day: "2026-10-01")
        readings["albumin"] = [Reading(day: "2026-03-05", value: 43, unit: "g/L"), Reading(day: "2026-05-03", value: 43, unit: "g/L")]
        let draw = BloodAgePanel.fullest(readings)
        XCTAssertEqual(draw.gaps, [.init(key: "albumin", reason: .otherDay("2026-05-03"))])
    }

    func testAnInexactResultIsNamed() {
        var readings = panel(day: "2026-10-01")
        for bad in [Reading(day: "2026-10-01", value: 10, unit: "mg/L", limit: ">"), Reading(day: "2026-10-01", value: 0, unit: "mg/L")] {
            readings["crp"] = [bad]
            XCTAssertEqual(BloodAgePanel.fullest(readings).gaps, [.init(key: "crp", reason: .inexact)])
        }
        readings["crp"] = [Reading(day: "2026-10-01", value: 0.6, unit: "mg/L", limit: "<")]
        XCTAssertEqual(BloodAgePanel.fullest(readings).values["crp"] ?? 0, 0.06, accuracy: 1e-9)
    }

    /// Nine markers over two days are no complete draw: the fullest day counts, the newest of two equal ones.
    func testDaysAreNeverMixed() {
        let older = panel(day: "2026-10-01"), newer = panel(day: "2026-11-01")
        let both = older.merging(newer) { $0 + $1 }
        XCTAssertEqual(BloodAgePanel.fullest(both).day, "2026-11-01")
        XCTAssertEqual(BloodAgePanel.draws(both).map(\.day), ["2026-10-01", "2026-11-01"])
        XCTAssertTrue(BloodAgePanel.draws(both).allSatisfy(\.gaps.isEmpty))
        let blood = Set(["mcv", "rdw", "wbc", "lymphocytes_pct"])
        let split = panel(day: "2026-10-01", without: blood)
            .merging(panel(day: "2026-11-01", without: Set(BloodAgePanel.keys).subtracting(blood))) { $0 + $1 }
        XCTAssertEqual(split.count, 9)
        let draw = BloodAgePanel.fullest(split)
        XCTAssertEqual(draw.values.count, 5)
        XCTAssertEqual(draw.gaps.map(\.reason), Array(repeating: .otherDay("2026-11-01"), count: 4))
    }

    func testNoResultsAtAll() {
        let draw = BloodAgePanel.fullest([:])
        XCTAssertNil(draw.day)
        XCTAssertEqual(draw.gaps.map(\.key), BloodAgePanel.keys)
        XCTAssertTrue(draw.gaps.allSatisfy { $0.reason == .absent })
    }

    /// A value stored with the wrong unit counted, so the page said 9 of 9 and gave no age, or a wrong one.
    func testAValueNoBloodHasIsNamed() {
        let wrong: [(String, Double, String)] = [
            ("wbc", 4800, "K/µL"), ("wbc", 4.8, "/µL"), ("albumin", 4.3, "g/L"), ("albumin", 43, "g/dL"),
            ("creatinine", 1, "µmol/L"), ("creatinine", 88, "mg/dL"), ("fasting_glucose", 95, "mmol/L"),
            ("fasting_glucose", 5, "mg/dL"), ("lymphocytes_pct", 0.3, "%"), ("rdw", 42, "%"), ("mcv", 0.09, "fL"),
        ]
        for (key, value, unit) in wrong {
            var readings = panel(day: "2026-10-01")
            readings[key] = [Reading(day: "2026-10-01", value: value, unit: unit)]
            let draw = BloodAgePanel.fullest(readings)
            XCTAssertEqual(draw.gaps.map(\.key), [key], "\(key) \(value) \(unit)")
            XCTAssertEqual(draw.values.count, 8, "\(key) \(value) \(unit)")
        }
    }

    func testTheReasonCarriesTheStoredValueAndUnit() {
        var readings = panel(day: "2026-10-01")
        readings["wbc"] = [Reading(day: "2026-10-01", value: 4800, unit: "K/µL")]
        XCTAssertEqual(BloodAgePanel.fullest(readings).gaps, [.init(key: "wbc", reason: .range(value: 4800, unit: "K/µL"))])
    }

    /// The same count saved under two devices, once with the wrong unit: the row that can be used shows.
    func testTheRowWithTheRightUnitShows() {
        let units = ["K/µL", "/µL"]
        for order in [units, units.reversed()] {
            let rows = order.map {
                LabMarkerRow(id: $0, deviceId: $0, markerKey: "wbc", category: "bloodPanel", day: "2026-10-01", takenAt: 1,
                             value: 4800, valueText: nil, unit: $0, source: "manual", note: nil, referenceText: nil)
            }
            XCTAssertEqual(WhoopStore.eachReadingOnce(rows, usable: BloodAgePanel.usable).map(\.unit), ["/µL"])
        }
    }

    /// Results of very ill people are real and still count.
    func testAnExtremeButRealResultCounts() {
        let real: [(String, Double, String)] = [
            ("wbc", 300, "K/µL"), ("wbc", 0.2, "K/µL"), ("albumin", 1.5, "g/dL"), ("creatinine", 20, "mg/dL"),
            ("fasting_glucose", 800, "mg/dL"), ("crp", 500, "mg/L"), ("lymphocytes_pct", 95, "%"), ("rdw", 30, "%"),
            ("mcv", 130, "fL"), ("alp", 3000, "U/L"),
        ]
        for (key, value, unit) in real {
            var readings = panel(day: "2026-10-01")
            readings[key] = [Reading(day: "2026-10-01", value: value, unit: unit)]
            XCTAssertEqual(BloodAgePanel.fullest(readings).gaps, [], "\(key) \(value) \(unit)")
        }
    }

    /// Two rows of one marker and day: the one that can be used counts, whichever comes last.
    func testTheUsableRowOfADayCounts() {
        let good = Reading(day: "2026-10-01", value: 6, unit: "K/µL")
        for bad in [Reading(day: "2026-10-01", value: 6.1, unit: ""), Reading(day: "2026-10-01", value: 6000, unit: "K/µL")] {
            for rows in [[good, bad], [bad, good]] {
                var readings = panel(day: "2026-10-01")
                readings["wbc"] = rows
                XCTAssertEqual(BloodAgePanel.fullest(readings).values["wbc"], 6)
            }
        }
    }
}
