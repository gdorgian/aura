import XCTest
@testable import StrandAnalytics

final class VitalityEngineTests: XCTestCase {

    /// An average-for-their-age person nets ~0 hazard → Body Age == chronological age, Vitality 50.
    /// Exercise follows Lee 2022 at its anchors; strength follows Momma 2022 and never adds years.
    func testExerciseAndStrengthCurves() {
        XCTAssertEqual(VitalityEngine.exerciseLnHazard(minutesPerWeek: 0), log(1 / 0.79), accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.exerciseLnHazard(minutesPerWeek: 150), 0, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.exerciseLnHazard(minutesPerWeek: 450), log(0.92), accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.exerciseLnHazard(minutesPerWeek: 900), log(0.92), accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.strengthLnHazard(minutesPerWeek: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.strengthLnHazard(minutesPerWeek: 45), log(0.85), accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.strengthLnHazard(minutesPerWeek: 300), log(0.95), accuracy: 1e-9)
        for m in stride(from: 0.0, through: 400, by: 10) { XCTAssertLessThanOrEqual(VitalityEngine.strengthLnHazard(minutesPerWeek: m), 0) }
    }

    /// Workout factors refine body age but never make one alone, and nil (no workouts logged) adds nothing.
    func testWorkoutFactorsAreOptional() {
        let only = VitalityEngine.Inputs(chronoAge: 40, exerciseMinutesPerWeek: 0, strengthMinutesPerWeek: 60)
        XCTAssertNil(VitalityEngine.compute(only))
        let base = VitalityEngine.Inputs(chronoAge: 40, restingHR: 60, restingHRNorm: 60, sleepHours: 7.5, steps: 7000)
        XCTAssertEqual(VitalityEngine.compute(base)?.bodyAge ?? 0, 40, accuracy: 0.01)
        var trained = base
        trained.exerciseMinutesPerWeek = 150
        trained.strengthMinutesPerWeek = 45
        // 0 for the guideline exercise, about −1.4 yr for 45 min of strength (ln 0.85 × 0.75 ÷ ln2/8).
        XCTAssertEqual(VitalityEngine.compute(trained)?.bodyAge ?? 0, 40 + log(0.85) * 0.75 / (log(2.0) / 8), accuracy: 0.01)
    }

    /// Alcohol follows Wood 2018: nothing up to 100 g a week, then Wood's years at each band's middle.
    func testAlcoholCurve() {
        XCTAssertEqual(VitalityEngine.alcoholLnHazard(gramsPerWeek: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.alcoholLnHazard(gramsPerWeek: 100), 0, accuracy: 1e-9)
        let perYear = log(2.0) / 8
        XCTAssertEqual(VitalityEngine.alcoholLnHazard(gramsPerWeek: 150) / perYear, 0.5, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.alcoholLnHazard(gramsPerWeek: 275) / perYear, 1.5, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.alcoholLnHazard(gramsPerWeek: 900) / perYear, 4.5, accuracy: 1e-9)
    }

    /// Blood joins as a weighted mean by age and freshness; a stale or missing test changes nothing.
    func testBloodBlend() {
        let base = VitalityEngine.Inputs(chronoAge: 40, restingHR: 60, restingHRNorm: 60, sleepHours: 7.5, steps: 7000)
        XCTAssertEqual(VitalityEngine.compute(base)?.bodyAge ?? 0, 40, accuracy: 0.01)
        var fresh = base
        fresh.bloodAge = 30; fresh.bloodFreshness = 1
        // Age 40: blood weight 0.5, wearable 0.5, so the mean of 40 and 30.
        XCTAssertEqual(VitalityEngine.compute(fresh)?.bodyAge ?? 0, 35, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.compute(fresh)?.bloodYears ?? 0, -5, accuracy: 0.01)
        var stale = fresh
        stale.bloodFreshness = VitalityEngine.bloodFreshness(days: 400)
        XCTAssertEqual(VitalityEngine.compute(stale)?.bodyAge ?? 0, 40, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.bloodWeight(age: 20), 0.3, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.bloodWeight(age: 60), 0.7, accuracy: 1e-9)
    }

    /// Nutrition: the middle adds nothing; the ends sit half of Shan 2023's top-vs-bottom ln(0.80) apart.
    func testNutritionCurve() {
        XCTAssertEqual(VitalityEngine.nutritionLnHazard(score: 50), 0, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.nutritionLnHazard(score: 90) - VitalityEngine.nutritionLnHazard(score: 10), log(0.80), accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.nutritionLnHazard(score: 100), VitalityEngine.nutritionLnHazard(score: 90), accuracy: 1e-9)
    }

    /// Smoking follows Jha 2013: current 10 years, quitting young nearly all of them back, never adds none.
    func testSmoking() {
        XCTAssertEqual(VitalityEngine.Smoking.current.yearsLost, 10)
        XCTAssertEqual(VitalityEngine.Smoking.quitBefore35.yearsLost, 0)
        let base = VitalityEngine.Inputs(chronoAge: 40, restingHR: 60, restingHRNorm: 60, sleepHours: 7.5, steps: 7000)
        var smoker = base
        smoker.smoking = .current
        XCTAssertEqual(VitalityEngine.compute(smoker)?.bodyAge ?? 0, 40 + 10 * 0.75, accuracy: 0.01)
        var never = base
        never.smoking = .never
        XCTAssertEqual(VitalityEngine.compute(never)?.bodyAge ?? 0, 40, accuracy: 0.01)
    }

    /// A thin measure counts for part of its effect, and thin wearable data lets blood weigh more.
    func testConfidence() {
        var full = VitalityEngine.Inputs(chronoAge: 40, restingHR: 70, restingHRNorm: 60, sleepHours: 7.5, steps: 7000)
        let fullAge = VitalityEngine.compute(full)?.bodyAge ?? 0
        full.confidence = ["rhr": 0.5]
        let half = VitalityEngine.compute(full)?.bodyAge ?? 0
        XCTAssertEqual(half - 40, (fullAge - 40) / 2, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.compute(full)?.confidence ?? 0, (0.5 + 1 + 1) / 3, accuracy: 1e-9)

        var sure = VitalityEngine.Inputs(chronoAge: 40, restingHR: 60, restingHRNorm: 60, sleepHours: 7.5, steps: 7000)
        sure.bloodAge = 30; sure.bloodFreshness = 1
        var thin = sure
        thin.confidence = ["rhr": 0.2, "sleep": 0.2, "steps": 0.2]
        XCTAssertLessThan(VitalityEngine.compute(thin)?.bodyAge ?? 99, VitalityEngine.compute(sure)?.bodyAge ?? 0)
    }

    func testAveragePersonReadsAtTheirAge() {
        let r = VitalityEngine.compute(.init(
            chronoAge: 40, restingHR: 65, restingHRNorm: 65, vo2max: 45, expectedVO2max: 45,
            sleepHours: 7.5, sleepConsistency: 0.75, rmssd: 45, rmssdNorm: 45, steps: 7000))!
        XCTAssertEqual(r.bodyAge, 40, accuracy: 0.01)
        XCTAssertEqual(r.vitality, 50, accuracy: 0.01)
        XCTAssertEqual(r.deltaYears, 0, accuracy: 0.01)
        XCTAssertEqual(r.factorsUsed, 6)
    }

    /// A clearly healthy person reads younger + higher vitality (hand-computed Δage ≈ −7.58).
    func testHealthyPersonIsYounger() {
        let r = VitalityEngine.compute(.init(
            chronoAge: 40, restingHR: 52, restingHRNorm: 65, vo2max: 55.5, expectedVO2max: 45,
            sleepHours: 7.5, sleepConsistency: 0.9, rmssd: 54, rmssdNorm: 45, steps: 11000))!
        XCTAssertEqual(r.bodyAge, 32.42, accuracy: 0.1)
        XCTAssertEqual(r.vitality, 68.95, accuracy: 0.2)
        XCTAssertGreaterThan(r.deltaYears, 0)   // younger than chrono age
    }

    /// A clearly unhealthy person reads older + lower vitality (hand-computed Δage ≈ +9.71).
    func testUnhealthyPersonIsOlder() {
        let r = VitalityEngine.compute(.init(
            chronoAge: 40, restingHR: 80, restingHRNorm: 65, vo2max: 34.5, expectedVO2max: 45,
            sleepHours: 5.5, sleepConsistency: 0.5, rmssd: 31.5, rmssdNorm: 45, steps: 3000))!
        XCTAssertEqual(r.bodyAge, 49.71, accuracy: 0.1)
        XCTAssertEqual(r.vitality, 25.73, accuracy: 0.2)
        XCTAssertLessThan(r.deltaYears, 0)      // older than chrono age
    }

    /// Below the minimum-factor honesty gate → nil (don't show a number on too little data).
    func testNilBelowMinFactors() {
        XCTAssertNil(VitalityEngine.compute(.init(chronoAge: 40, restingHR: 65, restingHRNorm: 65, sleepHours: 7.5))) // 2 factors
        XCTAssertNotNil(VitalityEngine.compute(.init(chronoAge: 40, restingHR: 65, restingHRNorm: 65, sleepHours: 7.5,
                                                     sleepConsistency: 0.75)))                     // 3 factors
    }

    /// Body Age + Vitality stay within their clamped ranges at the extremes.
    func testClamps() {
        let young = VitalityEngine.compute(.init(
            chronoAge: 22, restingHR: 40, restingHRNorm: 65, vo2max: 70, expectedVO2max: 40,
            sleepHours: 7.5, sleepConsistency: 1.0, rmssd: 90, rmssdNorm: 45, steps: 11000))!
        XCTAssertGreaterThanOrEqual(young.bodyAge, VitalityEngine.minBodyAge)
        XCTAssertLessThanOrEqual(young.vitality, 100)
        XCTAssertGreaterThanOrEqual(young.vitality, 0)

        let old = VitalityEngine.compute(.init(
            chronoAge: 85, restingHR: 110, restingHRNorm: 65, vo2max: 12, expectedVO2max: 35,
            sleepHours: 3, sleepConsistency: 0.1, rmssd: 8, rmssdNorm: 30, steps: 200))!
        XCTAssertLessThanOrEqual(old.bodyAge, VitalityEngine.maxBodyAge)
        XCTAssertGreaterThanOrEqual(old.vitality, 0)
    }

    func testRmssdNormByAge() {
        XCTAssertEqual(VitalityEngine.rmssdNorm(forAge: 20), 47, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.rmssdNorm(forAge: 40), 33, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.rmssdNorm(forAge: 45), 31, accuracy: 0.01)   // halfway 33→29
        XCTAssertEqual(VitalityEngine.rmssdNorm(forAge: 90), 20, accuracy: 0.01)   // clamps to last anchor
    }

    func testSleepConsistency() {
        XCTAssertEqual(VitalityEngine.sleepConsistency(nightlyHours: [7, 7, 7, 7])!, 1.0, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.sleepConsistency(nightlyHours: [6, 8, 6, 8])!, 0.857, accuracy: 0.005)
        XCTAssertNil(VitalityEngine.sleepConsistency(nightlyHours: [7, 7]))   // < 3 nights
    }

    /// Contributions carry the right sign: a low resting HR is protective (negative), a high one ages you.
    func testContributionSigns() {
        let lowRHR = VitalityEngine.contributions(.init(chronoAge: 40, restingHR: 50, restingHRNorm: 65))
            .first { $0.key == "rhr" }!
        XCTAssertLessThan(lowRHR.lnHazard, 0)
        let highRHR = VitalityEngine.contributions(.init(chronoAge: 40, restingHR: 85, restingHRNorm: 65))
            .first { $0.key == "rhr" }!
        XCTAssertGreaterThan(highRHR.lnHazard, 0)
    }

    func testContributionYearsUseTheSameMappingAsBodyAge() {
        let inputs = VitalityEngine.Inputs(
            chronoAge: 40, restingHR: 52, restingHRNorm: 65, vo2max: 55.5, expectedVO2max: 45,
            sleepHours: 7.5, sleepConsistency: 0.9, rmssd: 54, rmssdNorm: 45, steps: 11_000
        )
        let contributions = VitalityEngine.contributions(inputs)
        let attributedYears = contributions.map { VitalityEngine.ageEffectYears(for: $0) }.reduce(0, +)
        let result = VitalityEngine.compute(inputs)!
        XCTAssertEqual(result.bodyAge - result.chronoAge, attributedYears, accuracy: 1e-9)
    }
}

// MARK: - The VO₂max term (added when Body Age was finally given its strongest input)

extension VitalityEngineTests {
    func testVo2maxNormFallsWithAgeAndSeparatesSexes() {
        XCTAssertGreaterThan(VitalityEngine.vo2maxNorm(forAge: 25, sex: "male"),
                             VitalityEngine.vo2maxNorm(forAge: 65, sex: "male"))
        XCTAssertGreaterThan(VitalityEngine.vo2maxNorm(forAge: 40, sex: "male"),
                             VitalityEngine.vo2maxNorm(forAge: 40, sex: "female"))
    }

    func testVo2maxNormInterpolatesAndHoldsOutsideTheAnchors() {
        let thirty = VitalityEngine.vo2maxNorm(forAge: 30, sex: "male")
        XCTAssertLessThan(thirty, VitalityEngine.vo2maxNorm(forAge: 25, sex: "male"))
        XCTAssertGreaterThan(thirty, VitalityEngine.vo2maxNorm(forAge: 35, sex: "male"))
        // Outside the anchor range the curve holds rather than extrapolating into nonsense.
        XCTAssertEqual(VitalityEngine.vo2maxNorm(forAge: 18, sex: "male"),
                       VitalityEngine.vo2maxNorm(forAge: 25, sex: "male"))
        XCTAssertEqual(VitalityEngine.vo2maxNorm(forAge: 95, sex: "female"),
                       VitalityEngine.vo2maxNorm(forAge: 75, sex: "female"))
    }

    func testUnstatedSexTakesTheMidpointRatherThanAssumingMale() {
        let age = 45.0
        let male = VitalityEngine.vo2maxNorm(forAge: age, sex: "male")
        let female = VitalityEngine.vo2maxNorm(forAge: age, sex: "female")
        XCTAssertEqual(VitalityEngine.vo2maxNorm(forAge: age, sex: "nonbinary"),
                       (male + female) / 2, accuracy: 1e-9)
    }

    func testFitterThanTheAgeNormIsProtectiveAndReadsAsAYoungerBody() {
        let age = 40.0
        let norm = VitalityEngine.vo2maxNorm(forAge: age, sex: "male")
        func inputs(_ vo2: Double) -> VitalityEngine.Inputs {
            VitalityEngine.Inputs(chronoAge: age, restingHR: 65, restingHRNorm: 65, vo2max: vo2, expectedVO2max: norm,
                                  sleepHours: 7.5, rmssd: VitalityEngine.rmssdNorm(forAge: age),
                                  rmssdNorm: VitalityEngine.rmssdNorm(forAge: age))
        }
        guard let fit = VitalityEngine.compute(inputs(norm + 7)),
              let unfit = VitalityEngine.compute(inputs(norm - 7)) else {
            return XCTFail("both inputs carry ≥3 factors and must produce a result")
        }
        XCTAssertLessThan(fit.bodyAge, unfit.bodyAge)
        let driver = VitalityEngine.contributions(inputs(norm + 7)).first { $0.key == "vo2max" }
        XCTAssertNotNil(driver, "the fitness term must appear in the driver breakdown")
        XCTAssertLessThan(driver?.lnHazard ?? 0, 0, "fitter than the norm is protective")
    }

    /// A VO₂max with no reference is not evidence — the term must drop out rather than score against 0.
    func testVo2maxWithoutAReferenceContributesNothing() {
        let inputs = VitalityEngine.Inputs(chronoAge: 40, restingHR: 65, restingHRNorm: 65, vo2max: 45,
                                           sleepHours: 7.5, rmssd: 33, rmssdNorm: 33)
        XCTAssertNil(VitalityEngine.contributions(inputs).first { $0.key == "vo2max" })
    }

    func testOneNightIsNotEnough() {
        // One night already carries resting HR, HRV and sleep: three factors, but not a week.
        var inputs = VitalityEngine.Inputs(chronoAge: 40, restingHR: 60, restingHRNorm: 65, sleepHours: 7.5,
                                           rmssd: 40, rmssdNorm: 33, nightsObserved: 1)
        XCTAssertNil(VitalityEngine.compute(inputs))
        inputs.nightsObserved = VitalityEngine.minNights
        XCTAssertNotNil(VitalityEngine.compute(inputs))
    }

    func testCalibrationIsTwoWeeksOfNights() {
        XCTAssertEqual(VitalityEngine.calibrationNights, 14)
        XCTAssertGreaterThan(VitalityEngine.calibrationNights, VitalityEngine.minNights)
    }

    // MARK: Waist to height

    private func base(_ w: Double? = nil) -> VitalityEngine.Inputs {
        .init(chronoAge: 40, restingHR: 65, restingHRNorm: 65, vo2max: 45, expectedVO2max: 45, sleepHours: 7.5,
              sleepConsistency: 0.75, rmssd: 45, rmssdNorm: 45, steps: 7000, waistToHeight: w)
    }

    /// At or below 0.5 the waist adds nothing (U-shaped risk: thinner is never rewarded).
    func testWaistAtOrBelowReferenceAddsNothing() {
        XCTAssertEqual(VitalityEngine.compute(base(0.5))!.bodyAge, 40, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.compute(base(0.42))!.bodyAge, 40, accuracy: 0.01)
    }

    /// +0.1 above the reference is ln(1.24) of hazard, × 0.75 overlap ÷ 0.0866 per year ≈ +1.86 years.
    func testWaistAboveReferenceAddsYears() {
        let r = VitalityEngine.compute(base(0.6))!
        XCTAssertEqual(r.bodyAge - 40, log(1.24) * 0.75 / (log(2.0) / 8), accuracy: 0.01)
        XCTAssertEqual(r.factorsUsed, 7)
    }

    /// The effect is capped at +0.3 over the reference.
    func testWaistIsCapped() {
        XCTAssertEqual(VitalityEngine.compute(base(0.8))!.bodyAge, VitalityEngine.compute(base(1.2))!.bodyAge, accuracy: 0.001)
    }

    /// The waist never stands in for a wearable input: two wearable factors plus a waist is still nil.
    func testWaistDoesNotCountTowardMinimum() {
        XCTAssertNil(VitalityEngine.compute(.init(chronoAge: 40, restingHR: 65, restingHRNorm: 65, sleepHours: 7.5, waistToHeight: 0.55)))
    }

    // MARK: Body fat

    private func fat(_ bf: Double?, ref: Double? = 25, waist: Double? = nil, age: Double = 40) -> VitalityEngine.Inputs {
        .init(chronoAge: age, restingHR: 65, restingHRNorm: 65, vo2max: 45, expectedVO2max: 45, sleepHours: 7.5,
              sleepConsistency: 0.75, rmssd: 45, rmssdNorm: 45, steps: 7000,
              waistToHeight: waist, bodyFatPercent: bf, bodyFatReference: ref)
    }

    /// At or under the sex's lowest-risk point it adds nothing.
    func testBodyFatAtOrBelowReferenceAddsNothing() {
        XCTAssertEqual(VitalityEngine.compute(fat(25))!.bodyAge, 40, accuracy: 0.01)
        XCTAssertEqual(VitalityEngine.compute(fat(12))!.bodyAge, 40, accuracy: 0.01)
    }

    /// +10 points over is ln(1.11) of hazard ≈ +0.90 years after the overlap shrink.
    func testBodyFatAboveReferenceAddsYears() {
        XCTAssertEqual(VitalityEngine.compute(fat(35))!.bodyAge - 40, log(1.11) * 0.75 / (log(2.0) / 8), accuracy: 0.01)
    }

    /// The waist wins when both exist, so the same fat is never counted twice.
    func testWaistReplacesBodyFat() {
        let r = VitalityEngine.compute(fat(40, waist: 0.5))!
        XCTAssertFalse(r.contributions.contains { $0.key == "bodyfat" })
        XCTAssertEqual(r.bodyAge, 40, accuracy: 0.01)
    }

    /// Skipped from 60 (no clear effect there), without a reference, and never toward the minimum.
    func testBodyFatSkippedWhereUnsupported() {
        XCTAssertFalse(VitalityEngine.compute(fat(40, age: 62))!.contributions.contains { $0.key == "bodyfat" })
        XCTAssertFalse(VitalityEngine.compute(fat(40, ref: nil))!.contributions.contains { $0.key == "bodyfat" })
        XCTAssertNil(VitalityEngine.compute(.init(chronoAge: 40, restingHR: 65, restingHRNorm: 65, sleepHours: 7.5,
                                                  bodyFatPercent: 40, bodyFatReference: 25)))
        XCTAssertEqual(VitalityEngine.bodyFatReference(sex: "female"), 35)
    }

    // MARK: Resting HR reference

    func testRestingHRNormHitsItsAnchors() {
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 24, sex: "male"), 54.3, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 24, sex: "female"), 61.3, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 75, sex: "male"), 49.9, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 82, sex: "female"), 51.7, accuracy: 1e-9)
    }

    func testRestingHRNormInterpolatesAndHoldsOutsideTheAnchors() {
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 50, sex: "male"), (54.0 + 53.2) / 2, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 18, sex: "male"), 54.3, accuracy: 1e-9)
        XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: 95, sex: "female"), 51.7, accuracy: 1e-9)
    }

    func testRestingHRNormForUnstatedSexIsTheMidpoint() {
        for age in [20.0, 37, 61, 90] {
            let mid = (VitalityEngine.restingHRNorm(forAge: age, sex: "male")
                       + VitalityEngine.restingHRNorm(forAge: age, sex: "female")) / 2
            XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: age, sex: ""), mid, accuracy: 1e-9)
            XCTAssertEqual(VitalityEngine.restingHRNorm(forAge: age, sex: "Male"),
                           VitalityEngine.restingHRNorm(forAge: age, sex: "male"), accuracy: 1e-9)
        }
    }

    func testRestingHRAtItsReferenceContributesNothing() {
        let ref = VitalityEngine.restingHRNorm(forAge: 30, sex: "female")
        let c = VitalityEngine.contributions(.init(chronoAge: 30, restingHR: ref, restingHRNorm: ref))
        XCTAssertEqual(c.first { $0.key == "rhr" }?.lnHazard ?? .nan, 0, accuracy: 1e-12)
    }

    func testRestingHRWithoutAReferenceContributesNothing() {
        let c = VitalityEngine.contributions(.init(chronoAge: 30, restingHR: 50))
        XCTAssertNil(c.first { $0.key == "rhr" })
    }

    /// A night minimum of 52 bpm is about average for a 40-year-old man on the night measure, so it
    /// must not read as protective the way it did against the old seated-type 65.
    func testTypicalNightMinimumIsNearNeutral() {
        let ref = VitalityEngine.restingHRNorm(forAge: 40, sex: "male")
        let c = VitalityEngine.contributions(.init(chronoAge: 40, restingHR: 52, restingHRNorm: ref))
        let years = VitalityEngine.ageEffectYears(for: c.first { $0.key == "rhr" }!)
        XCTAssertLessThan(abs(years), 0.3)
    }
}
