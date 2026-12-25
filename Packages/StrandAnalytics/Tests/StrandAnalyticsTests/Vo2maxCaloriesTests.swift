import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The Keytel 2005 FITNESS-ADJUSTED calorie path: when a resting HR is known, a Uth VO2max
/// (15.3·HRmax/HRrest) is threaded into the more accurate Keytel equation that reads fitness; with
/// no resting HR the estimator falls back to the base (fitness-blind) model (`Calories.activeRows`).
/// Expected values hand-computed from those constants.
final class Vo2maxCaloriesTests: XCTestCase {

    func testVo2maxForIsUthAndNilWithoutRestingHR() {
        XCTAssertEqual(Calories.vo2maxFor(hrmax: 190.0, restingHR: 50.0)!, 58.14, accuracy: 1e-9)
        XCTAssertNil(Calories.vo2maxFor(hrmax: 190.0, restingHR: nil))
        XCTAssertNil(Calories.vo2maxFor(hrmax: 190.0, restingHR: 0.0))
        XCTAssertNil(Calories.vo2maxFor(hrmax: 0.0, restingHR: 50.0))
    }

    func testActiveRateUsesFitnessModelWhenVo2maxKnown() {
        let r = Calories.activeKcalPerS(Calories.male, hr: 150.0, hrmax: 190.0, weightKg: 80.0, age: 30.0, vo2max: 58.14)
        XCTAssertEqual(r, 0.248825127469726, accuracy: 1e-12)
    }

    func testActiveRateFallsBackToBaseWhenNoVo2max() {
        let base = Calories.activeKcalPerS(Calories.male, hr: 150.0, hrmax: 190.0, weightKg: 80.0, age: 30.0, vo2max: nil)
        let row = Calories.activeRows.male
        XCTAssertEqual(base, (row.hr * 150 + row.weight * 80 + row.age * 30 + row.alpha) / 251.04, accuracy: 1e-12)
        // The whole point: the fitness anchor MOVES the number (here it is higher).
        let fit = Calories.activeKcalPerS(Calories.male, hr: 150.0, hrmax: 190.0, weightKg: 80.0, age: 30.0, vo2max: 58.14)
        XCTAssertNotEqual(fit, base)
    }

    func testFemaleAndNonbinaryFitnessCoeffs() {
        XCTAssertEqual(
            Calories.activeKcalPerS(Calories.female, hr: 150.0, hrmax: 190.0, weightKg: 80.0, age: 30.0, vo2max: 58.14),
            0.18585803059273417, accuracy: 1e-12)
        XCTAssertEqual(
            Calories.activeKcalPerS(Calories.nonbinary, hr: 150.0, hrmax: 190.0, weightKg: 80.0, age: 30.0, vo2max: 58.14),
            0.2173415790312301, accuracy: 1e-12)
    }

    func testBoutThreadsVo2maxWhenRestingHRKnown() {
        // Dense 1 Hz bout, 60 s all at HR 150 (well above the 92 bpm active gate for RHR 50 / HRmax 190),
        // male 80 kg / age 30. Every second is billed the fitness active rate → total = 60 × that rate.
        let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")
        let hr = (0..<60).map { HRSample(ts: $0, bpm: 150) }
        let kcal = Calories.estimateBoutCalories(hr, profile: profile, hrmax: 190.0, restingHR: 50.0).0
        XCTAssertEqual(kcal, 0.248825127469726 * 60, accuracy: 1e-9)
    }

    /// Unknown sex: each sex's rate is clamped at zero before averaging. At a low pulse the male row
    /// goes negative while the female row stays positive, so the average is half the female rate.
    func testUnknownSexAveragesClampedRates() {
        let male = Calories.activeKcalPerS(Calories.male, hr: 60, hrmax: 190, weightKg: 40, age: 18)
        let female = Calories.activeKcalPerS(Calories.female, hr: 60, hrmax: 190, weightKg: 40, age: 18)
        XCTAssertEqual(male, 0)
        XCTAssertGreaterThan(female, 0)
        XCTAssertEqual(Calories.activeKcalPerS(Calories.nonbinary, hr: 60, hrmax: 190, weightKg: 40, age: 18),
                       female / 2, accuracy: 1e-12)
    }
}
