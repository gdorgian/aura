import XCTest
@testable import NOOP_Staging
import StrandAnalytics

/// Body age and its gap use exact age from the date of birth, not whole years (DX #115).
final class AgesExactAgeTests: XCTestCase {
    private let calendar = Calendar.current
    private let end = Date(timeIntervalSince1970: 1_797_000_000)

    private func born(yearsBefore years: Int, months: Int = 0, days: Int = 0) -> Date {
        calendar.date(byAdding: DateComponents(year: -years, month: -months, day: -days), to: end)!
    }

    /// Delta about −1.4 years: resting HR on its norm, plus 45 min of strength a week.
    private func inputs(age: Double) -> VitalityEngine.Inputs {
        VitalityEngine.Inputs(chronoAge: age, restingHR: 60, restingHRNorm: 60, sleepHours: 7.5, steps: 7000,
                              exerciseMinutesPerWeek: 150, strengthMinutesPerWeek: 45)
    }

    func testExactYearsCountsTheShareOfTheYear() {
        let dob = born(yearsBefore: 34, months: 11)
        XCTAssertEqual(ProfileStore.years(from: dob, to: end), 34)
        XCTAssertEqual(ProfileStore.exactYears(from: dob, to: end), 34.92, accuracy: 0.02)
    }

    /// 34 years 11 months: the gap is the model's delta, not the delta less the year's fraction.
    func testGapIsTheModelDeltaWithExactAge() throws {
        let dob = born(yearsBefore: 34, months: 11)
        let exact = ProfileStore.exactYears(from: dob, to: end)
        let delta = log(0.85) * 0.75 / (log(2.0) / 8)
        let result = try XCTUnwrap(VitalityEngine.compute(inputs(age: exact)))
        XCTAssertEqual(result.bodyAge, exact + delta, accuracy: 0.01)

        var record = NoopAgesRecord()
        record.bodyAge = result.bodyAge
        record.chronoAge = 34
        record.chronoAgeYears = exact
        let gap = try XCTUnwrap(record.bodyAge) - record.exactChronoAge
        XCTAssertEqual(gap, delta, accuracy: 0.01)
    }

    /// No one-year jump at a birthday: the day before and the day after read almost the same body age.
    func testBodyAgeDoesNotJumpAtABirthday() throws {
        let before = ProfileStore.exactYears(from: born(yearsBefore: 34, months: 11, days: 30), to: end)
        let after = ProfileStore.exactYears(from: born(yearsBefore: 35, days: 1), to: end)
        let a = try XCTUnwrap(VitalityEngine.compute(inputs(age: before))).bodyAge
        let b = try XCTUnwrap(VitalityEngine.compute(inputs(age: after))).bodyAge
        XCTAssertLessThan(abs(b - a), 0.02)
    }

    /// A record saved before the exact age existed still loads, and falls back to whole years.
    func testOldSavedRecordFallsBackToWholeYears() throws {
        var record = NoopAgesRecord()
        record.bodyAge = 33
        record.chronoAge = 34
        record.chronoAgeYears = 34.9
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json.removeValue(forKey: "chronoAgeYears")
        let old = try JSONDecoder().decode(NoopAgesRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.chronoAgeYears)
        XCTAssertEqual(old.exactChronoAge, 34)
    }
}
