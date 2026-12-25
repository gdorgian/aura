import XCTest
import StrandAnalytics
import WhoopStore
import StrandImport
@testable import NOOP_Staging

/// Lab import and Blood age (audit 19 Dec 2026, finding 03): an ambiguous report row stays out of the
/// health scores.
@MainActor
final class LabImportAccuracyTests: XCTestCase {
    private func byKey(_ rows: [String]) -> [String: LabReadCandidate] {
        Dictionary(LabReportReader.read(rows: rows).map { ($0.markerKey, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// A03.1: random and unlabelled glucose are not fasting glucose; urine albumin is not albumin; a glucose
    /// with no unit gets none.
    func testAmbiguousRowsKeepTheirPrintedName() {
        let found = byKey(["Random Glucose 112 mg/dL", "Urine albumin 4 mg/L", "Glucose 95"])
        XCTAssertNil(found["fasting_glucose"])
        XCTAssertNil(found["albumin"])
        XCTAssertEqual(found["custom_random_glucose"]?.value, 112)
        XCTAssertEqual(found["custom_urine_albumin"]?.value, 4)
        XCTAssertEqual(found["custom_glucose"]?.value, 95)
        XCTAssertEqual(found["custom_glucose"]?.unit, "")
        XCTAssertEqual(byKey(["Fasting glucose 5.1 mmol/L 3.9 - 5.5"])["fasting_glucose"]?.value, 5.1)
        XCTAssertEqual(byKey(["Albumin 43 g/L 35 - 52"])["albumin"]?.value, 43)
    }

    /// An unlabelled glucose asks whether it was fasted; a random one does not.
    func testOnlyAnUnlabelledGlucoseAsksAboutFasting() {
        XCTAssertEqual(byKey(["Glucose 95 mg/dL"])["custom_glucose"]?.asksFasting, true)
        XCTAssertEqual(byKey(["Γλυκόζη 95 mg/dL"]).values.first?.asksFasting, true)
        XCTAssertEqual(byKey(["Random Glucose 112 mg/dL"])["custom_random_glucose"]?.asksFasting, false)
        XCTAssertEqual(byKey(["Postprandial glucose 140 mg/dL"]).values.first?.asksFasting, false)
        XCTAssertEqual(byKey(["Urine albumin 4 mg/L"])["custom_urine_albumin"]?.asksFasting, false)
    }

    /// A limit shows with its sign in the Lab Book, never as the bare bound.
    func testALimitShowsWithItsSign() {
        XCTAssertEqual(reading("crp", 0.6, "mg/L", day: "2026-12-01", text: "<0.6").displayValue,
                       "<" + 0.6.formatted(.number.precision(.fractionLength(0...4))))
    }

    /// A03.2: "<0.6" keeps its sign.
    func testALimitKeepsItsSign() {
        let crp = byKey(["CRP | <0.6 mg/L | < 5"])["crp"]
        XCTAssertEqual(crp?.valueText, "<0.6")
        XCTAssertEqual(crp?.value, 0.6)
        XCTAssertEqual(crp?.unit, "mg/L")
    }

    private func reading(_ key: String, _ value: Double, _ unit: String, day: String, text: String? = nil) -> NoopLabReading {
        NoopLabReading(row: LabMarkerRow(id: "\(key)-\(day)", deviceId: "d", markerKey: key,
                                         category: LabMarkerCategory.bloodPanel.rawValue, day: day,
                                         takenAt: LabBookFormat.noonEpoch(day), value: value, valueText: text,
                                         unit: unit, source: "manual", note: nil, referenceText: nil),
                       value: value)
    }

    private let panel: [(String, Double, String)] = [
        ("albumin", 43, "g/L"), ("creatinine", 88.4, "µmol/L"), ("fasting_glucose", 5, "mmol/L"), ("crp", 1, "mg/L"),
        ("lymphocytes_pct", 30, "%"), ("mcv", 90, "fL"), ("rdw", 13, "%"), ("alp", 70, "U/L"), ("wbc", 6, "K/µL"),
    ]

    private func states(_ extra: [String: [NoopLabReading]] = [:], crpText: String? = nil) -> [String: NoopLabMarkerState] {
        Dictionary(uniqueKeysWithValues: panel.map { key, value, unit in
            let first = reading(key, value, unit, day: "2026-10-01", text: key == "crp" ? crpText : nil)
            return (key, NoopLabMarkerState(key: key, displayName: key, canonicalUnit: unit, decimals: 1,
                                            history: [first] + (extra[key] ?? [])))
        })
    }

    private func withProfile(_ body: () -> Void) {
        let key = "noop.energy.profileConfirmed"
        let before = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        body()
        UserDefaults.standard.set(before, forKey: key)
    }

    private let birth = Date(timeIntervalSince1970: 0)

    /// A03.3: a CRP retest 45 days later neither moves the panel's date nor mixes into it.
    func testBloodAgeUsesOneDraw() {
        withProfile {
            let retest = states(["crp": [reading("crp", 45, "mg/L", day: "2026-11-15")]])
            guard case let .ready(_, _, tested) = NoopBloodAge.compute(states: retest, dateOfBirth: birth) else {
                return XCTFail("expected a Blood age")
            }
            XCTAssertEqual(tested, HistoryDateWindow.date(dayKey: "2026-10-01"))
            let history = NoopBloodAge.history(states: retest, dateOfBirth: birth)
            XCTAssertEqual(history.count, 1)
            XCTAssertEqual(history.first?.values["crp"] ?? 0, 0.1, accuracy: 1e-9)
        }
    }

    /// A03.2: a limit is not an exact value, so Blood age asks for the marker instead.
    func testALimitIsNotUsedAsAValue() {
        withProfile {
            let result = NoopBloodAge.compute(states: states(crpText: ">10"), dateOfBirth: birth)
            XCTAssertEqual(result.gaps, [.init(key: "crp", reason: .inexact)])
            XCTAssertEqual(result.counted, 8)
        }
    }

    /// A lone CRP retest used to make the page say 6 of 9 beside a list of eight missing: the count, the list and
    /// the result now read the same test (25 Dec 2026).
    func testTheCountAndTheMissingListAgree() {
        withProfile {
            var s = states(["crp": [reading("crp", 2, "mg/L", day: "2026-11-15")]])
            for key in ["albumin", "creatinine", "alp"] { s[key] = nil }
            let result = NoopBloodAge.compute(states: s, dateOfBirth: birth)
            XCTAssertEqual(result.counted, 6)
            XCTAssertEqual(result.gaps.map(\.key), ["albumin", "creatinine", "alp"])
            XCTAssertFalse(result.hasUnusable)
        }
    }

    /// 25 Dec 2026: nine recorded results that give no age never read as a complete panel without a reason.
    func testNineResultsWithoutAnAgeSayWhy() {
        withProfile {
            var s = states()
            for (value, counted) in [(4800.0, 8), (500, 9)] {
                s["wbc"] = NoopLabMarkerState(key: "wbc", displayName: "wbc", canonicalUnit: "K/µL", decimals: 1,
                                              history: [reading("wbc", value, "K/µL", day: "2026-10-01")])
                let result = NoopBloodAge.compute(states: s, dateOfBirth: birth)
                XCTAssertFalse(result.isReady)
                XCTAssertEqual(result.counted, counted)
                XCTAssertTrue(result.hasUnusable)
            }
        }
    }

    /// CRP printed under the lab's lowest reading ("<0.6 mg/L") is the healthy result: Blood age reads it at the
    /// bound, so a healthy panel completes (review 20 Dec 2026).
    func testCrpUnderTheLowestReadingCompletesBloodAge() {
        withProfile {
            for text in ["<0.6", "≤0.6"] {
                var s = states()
                let crp = reading("crp", 0.6, "mg/L", day: "2026-10-01", text: text)
                s["crp"] = NoopLabMarkerState(key: "crp", displayName: "crp", canonicalUnit: "mg/L", decimals: 1,
                                              history: [crp])
                guard case .ready = NoopBloodAge.compute(states: s, dateOfBirth: birth) else {
                    return XCTFail("expected a Blood age for CRP \(text)")
                }
                XCTAssertEqual(NoopBloodAge.history(states: s, dateOfBirth: birth).first?.values["crp"] ?? 0, 0.06,
                               accuracy: 1e-9)
            }
        }
    }

    /// A03.4: no fixed sun advice for low vitamin D.
    func testVitaminDAdviceSendsToADoctor() {
        let low = NoopLabGuidance.guide("vitamin_d")?.low ?? []
        XCTAssertFalse(low.contains { $0.contains("sun") || $0.contains("10–30") })
        XCTAssertTrue(low.contains { $0.contains("doctor") })
    }
}
