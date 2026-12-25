import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The figures the method pages state, pinned by hand. A failure here means a constant moved: read the page's
/// words (`NoopMethodPages.swift`) against the new method, then change the figure below.
final class ScoreMethodNumbersTests: XCTestCase {
    func testRecovery() {
        typealias N = ScoreMethodNumbers.Recovery
        XCTAssertEqual([N.hrv, N.restingHR, N.sleep, N.breathing, N.skinTemperature], [0.55, 0.20, 0.15, 0.05, 0.05])
        XCTAssertEqual(N.hrv + N.restingHR + N.sleep + N.breathing + N.skinTemperature, 1, accuracy: 1e-9)
        XCTAssertEqual([N.greenFrom, N.yellowFrom, N.neutralSleep], [67, 34, 86])
        XCTAssertEqual([N.firstNights, N.settledNights, N.staleDays], [4, 14, 14])
        XCTAssertEqual(N.normalNight, 58)
    }

    /// The page says a missing input leaves its share to the others.
    func testRecoveryMissingInputsLeaveTheirShareToTheOthers() {
        let b = RecoveryScorer.DriverBaseline(mean: 50, spread: 5)
        let hrvOnly = RecoveryScorer.recovery(hrv: 55, rhr: 50, resp: nil, hrvBaseline: b, rhrBaseline: nil,
                                              respBaseline: nil, sleepPerf: nil)
        let all = RecoveryScorer.recovery(hrv: 55, rhr: 50, resp: 50, hrvBaseline: b, rhrBaseline: b,
                                          respBaseline: b, sleepPerf: RecoveryScorer.sleepPerfCenter, skinTempDev: 0)
        XCTAssertGreaterThan(hrvOnly ?? 0, all ?? 100)
    }

    func testSleep() {
        typealias N = ScoreMethodNumbers.Sleep
        XCTAssertEqual([N.duration, N.efficiency, N.regularity, N.deepAndREM], [0.50, 0.20, 0.20, 0.10])
        XCTAssertEqual([N.efficiencyZero, N.efficiencyFull, N.deepAndREMFull, N.deepFull], [0.80, 0.95, 0.50, 0.13])
        XCTAssertEqual([N.regularityDays, N.needNights, N.adultNeedHours, N.teenNeedHours], [4, 7, 8, 9])
        XCTAssertEqual(N.maxNeedHours, 9.5)
        XCTAssertEqual([N.strainAddOnMinutes, N.debtMinutes], [60, 120])
    }

    func testStrain() {
        typealias N = ScoreMethodNumbers.Strain
        XCTAssertEqual(N.peakPerTen, 4.83, accuracy: 0.01)
        XCTAssertEqual(N.averagePerTen, 18.82, accuracy: 0.01)
        XCTAssertEqual(N.offset, 10.88, accuracy: 0.01)
        XCTAssertEqual(N.workouts, 0.2883)
        XCTAssertEqual(N.workoutFloor, 0.20)
        XCTAssertEqual(N.harderMinute, 1.76, accuracy: 0.01)
        XCTAssertEqual([N.shortestMinutes, N.bridgedGapMinutes], [10, 15])
        // The exponential option.
        XCTAssertEqual([StrainScorer.banisterScale, StrainScorer.banisterBMen], [0.64, 1.92])
        XCTAssertEqual([StrainScorer.banisterScaleWomen, StrainScorer.banisterBWomen], [0.86, 1.67])
        XCTAssertEqual(StrainScorer.banisterSedentaryHRR, 0.10)
    }

    /// The page's sum, made by the scorer itself: a full day at 20 % of reserve with a peak at 60 %.
    func testStrainSumMatchesTheScorer() throws {
        typealias N = ScoreMethodNumbers.Strain
        let hr = (0..<1_440).map { HRSample(ts: $0 * 60, bpm: $0 < 5 ? 120 : 80) }
        let mean = hr.reduce(0.0) { $0 + Double($1.bpm) } / 1_440 - 60
        let day = try XCTUnwrap(DayStrainScorer.auraDayValue(hr, maxHR: 160, restingHR: 60))
        XCTAssertEqual(day, 6 * N.peakPerTen + mean / 10 * N.averagePerTen - N.offset, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(DayStrainScorer.adding(day, workouts: [70]) ?? 0, 70, "never below the hardest workout")
    }

    func testStress() {
        typealias N = ScoreMethodNumbers.Stress
        XCTAssertEqual([N.highMarginBpm, N.highFrom, N.firstDays], [15, 2, 4])
        XCTAssertEqual([N.fromHour, N.toHour, N.minimumReadings], [6, 22, 300])
        XCTAssertEqual(N.atCalm, 1.5)
        XCTAssertEqual([N.calmShare, N.movingShare], [0.10, 0.30])
        XCTAssertFalse(N.usesVariability, "the page says heart rate alone is read against your 30 days")
        let sd = DaytimeStress.marginToSigma(marginBPM: Double(N.highMarginBpm), atBand: Double(N.highFrom))
        XCTAssertEqual(DaytimeStress.squash(Double(N.highMarginBpm) / sd), 2, accuracy: 1e-9)
    }

    func testEnergy() {
        typealias N = ScoreMethodNumbers.Energy
        XCTAssertEqual([N.wakingDay, N.hardHourMen, N.hardHourWomen, N.stressedHour, N.calmHour], [23, 43, 47, 2, 3])
        XCTAssertEqual([N.movingReserve, N.hardReserve], [0.25, 0.8])
        XCTAssertEqual([N.stressFrom, N.staleMinutes], [2, 30])
        XCTAssertEqual(EnergyLevel.ease(Double(N.easesBelow)), 1, accuracy: 1e-9)
        XCTAssertLessThan(EnergyLevel.ease(Double(N.easesBelow) - 1), 1)
    }

    func testBodyAge() throws {
        typealias N = ScoreMethodNumbers.BodyAge
        XCTAssertEqual([N.strapMeasures, N.minMeasures, N.minNights, N.firstNights, N.band, N.doublingYears], [6, 3, 4, 14, 5, 8])
        XCTAssertEqual([N.overlapShare, N.bloodShareYoung, N.bloodShareOlder], [0.75, 0.3, 0.7])
        XCTAssertEqual([N.youngest, N.oldest], [20, 90])
        // The figures the engine holds inside `contributions`: neutral at the best sleep and the step reference,
        // and no more gain past the cap.
        func effect(_ key: String, _ inputs: VitalityEngine.Inputs) throws -> Double {
            try XCTUnwrap(VitalityEngine.contributions(inputs).first { $0.key == key }).lnHazard
        }
        XCTAssertEqual(try effect("sleep", .init(chronoAge: 40, sleepHours: N.bestSleepHours)), 0)
        XCTAssertGreaterThan(try effect("sleep", .init(chronoAge: 40, sleepHours: N.bestSleepHours + 1)), 0)
        XCTAssertGreaterThan(try effect("sleep", .init(chronoAge: 40, sleepHours: N.bestSleepHours - 1)), 0)
        XCTAssertEqual(try effect("steps", .init(chronoAge: 40, steps: Double(N.stepsReference))), 0)
        XCTAssertEqual(try effect("steps", .init(chronoAge: 40, steps: Double(N.stepsCap))),
                       try effect("steps", .init(chronoAge: 40, steps: Double(N.stepsCap) + 5_000)))
    }

    func testReadiness() {
        typealias N = ScoreMethodNumbers.Readiness
        XCTAssertEqual([N.averageNights, N.normalNights, N.shortNormalNights, N.firstNights, N.watchNights], [7, 60, 30, 14, 28])
        XCTAssertEqual(N.bandShare, 0.5)
        XCTAssertEqual([N.lowest, N.highest], [5, 250])
    }
}
