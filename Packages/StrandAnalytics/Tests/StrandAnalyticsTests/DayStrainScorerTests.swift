import XCTest
import Foundation
import WhoopProtocol
@testable import StrandAnalytics

final class DayStrainScorerTests: XCTestCase {
    // MARK: - A Fitbit's day (24 Dec 2026): one reading a minute and no strap

    /// Midnight to midnight, one reading a minute: asleep until 7:00, then an ordinary day at `awake` bpm that
    /// never reaches half of heart-rate reserve.
    private func quietMinutes(hours: Int = 24, awake: Int = 82) -> [HRSample] {
        (0..<hours * 60).map { HRSample(ts: $0 * 60, bpm: $0 < 420 ? 58 : awake + ($0 % 5) * 3) }
    }

    private func wearable(_ hr: [HRSample], workouts: [Double?] = []) -> Double? {
        DayStrainScorer.wearableDay(hr, maxHR: 180, restingHR: 58, workouts: workouts, method: .edwards,
                                    sex: "male", tables: nil, endTimestamp: 86_400)
    }

    func testAWearableDayWithoutAWorkoutHasAStrain() throws {
        let day = quietMinutes()
        XCTAssertEqual(DayStrainScorer.score(day, maxHR: nil, restingHR: 58, tables: nil), 0,
                       "without a maximum the same day reads 0, which is what was shown")
        let strain = try XCTUnwrap(wearable(day))
        XCTAssertGreaterThan(strain, 10)
        XCTAssertEqual(strain, DayStrainScorer.score(day, maxHR: 180, restingHR: 58, tables: nil, endTimestamp: 86_400),
                       "a strap day's own scale")
    }

    func testAWearableDayCountsItsWorkoutOnce() throws {
        let run = quietMinutes().map { (1_080..<1_125).contains($0.ts / 60) ? HRSample(ts: $0.ts, bpm: 150) : $0 }
        let session = try XCTUnwrap(StrainScorer.strain(run.filter { (1_080..<1_125).contains($0.ts / 60) }, maxHR: 180,
                                                        restingHR: 58, method: .curve))
        let read = try XCTUnwrap(wearable(run))
        let held = try XCTUnwrap(wearable(run, workouts: [session]))
        XCTAssertGreaterThan(held, read, "the day scale leaves sessions out, so the run adds its share")
        XCTAssertGreaterThanOrEqual(held, session, "never below its hardest session")
        XCTAssertLessThan(held, read + session, "a share, not the whole run a second time")
        XCTAssertEqual(held, DayStrainScorer.adding(read, workouts: [session]))
        XCTAssertEqual(held, wearable(run, workouts: [session]), "a second pass gives the same number")
        XCTAssertEqual(read, wearable(run, workouts: [nil]), "a session without a strain adds nothing")
    }

    func testAWearableDayWithNothingToSayHasNoNumber() {
        XCTAssertNil(wearable([]))
        XCTAssertNil(wearable([], workouts: [40]), "nothing read")
        XCTAssertNil(wearable(Array(quietMinutes().prefix(10))), "ten minutes")
        let night = (0..<120).map { HRSample(ts: $0 * 60, bpm: 58) }
        XCTAssertEqual(DayStrainScorer.score(night, maxHR: 180, restingHR: 58, tables: nil), 0)
        XCTAssertNil(wearable(night), "a part-day that has not risen above 0 is not a measured 0")
    }

    private var samples: [HRSample] {
        (0..<600).map { HRSample(ts: 3_000 + $0, bpm: 150) }
    }

    /// A made-up installed model: 10 of 21 for any day that has readings.
    private struct MadeUpModel: StrainModel {
        var identity = "made-up"
        func dayStrain21(_ hr: [HRSample], restingHR: Double, hrMax: Double, endTimestamp: Double?) -> Double? {
            hr.isEmpty ? nil : 10
        }
        func targetBand21(recovery: Double) -> ClosedRange<Double>? { nil }
    }
    private let tables = MadeUpModel()

    func testAnInstalledModelScoresTheDayAndMapsOntoTheEffortAxis() throws {
        var lines: [String] = []
        let value = try XCTUnwrap(DayStrainScorer.score(samples, maxHR: 185, restingHR: 50,
                                                       diag: { lines.append($0) }, tables: tables))
        XCTAssertEqual(value, 10 * 100 / 21, accuracy: 1e-12)
        XCTAssertNotEqual(value, StrainScorer.strain(samples, maxHR: 185, restingHR: 50))
        XCTAssertEqual(lines, ["effort method: local tables"])
    }

    func testCacheIdentityNamesTheMethodAndTheInstalledModel() {
        XCTAssertEqual(DayStrainScorer.cacheIdentity(tables: nil), "day-strain-v10:fallback=edwards:tables=absent")
        XCTAssertEqual(DayStrainScorer.cacheIdentity(method: .banister, tables: tables),
                       "day-strain-v10:fallback=banister:tables=made-up")
    }

    func testAbsentTablesRetainBanisterAndNameIt() {
        for method in [StrainScorer.Method.banister] {
            var lines: [String] = []
            let result = DayStrainScorer.score(samples, maxHR: 185, restingHR: 50,
                                               method: method, sex: "female",
                                               diag: { lines.append($0) }, tables: nil,
                                               endTimestamp: 3_600.5)
            XCTAssertEqual(result, StrainScorer.strain(samples, maxHR: 185, restingHR: 50,
                                                       method: method, sex: "female"))
            XCTAssertEqual(lines.last, "effort method: banister (fallback: tables absent)")
        }
    }

    func testMissingHRmaxNamesTheCalibrationGapWithAModelInstalled() {
        var lines: [String] = []
        let result = DayStrainScorer.score(samples, restingHR: 50, method: .banister,
                                           diag: { lines.append($0) }, tables: tables)
        XCTAssertEqual(result, StrainScorer.strain(samples, restingHR: 50, method: .banister))
        XCTAssertEqual(lines.last, "effort method: banister (fallback: HRmax unavailable)")
        XCTAssertFalse(lines.last?.contains("tables absent") ?? true)
    }

    func testExplicitEndExcludesPostWindowSamplesFromEachFallbackMethod() {
        let future = (0..<600).map { HRSample(ts: 3_600 + $0, bpm: 195) }
        for method in [StrainScorer.Method.edwards, .banister] {
            let expected = method == .edwards
                ? DayStrainScorer.auraDayValue(samples, maxHR: 185, restingHR: 50)
                : StrainScorer.strain(samples, maxHR: 185, restingHR: 50, method: method)
            let clipped = DayStrainScorer.score(samples + future, maxHR: 185, restingHR: 50,
                                                method: method, tables: nil, endTimestamp: 3_600)
            XCTAssertEqual(clipped, expected)
            guard method != .edwards else { continue }   // too few readings here for the day scale either way
            XCTAssertNotEqual(clipped,
                DayStrainScorer.score(samples + future, maxHR: 185, restingHR: 50, method: method, tables: nil),
                "the high post-window readings must make the fixture distinguish clipping")
        }
    }

    func testInvalidHRmaxNamesTheInvalidCalibration() {
        var lines: [String] = []
        XCTAssertNil(DayStrainScorer.score(samples, maxHR: 40, restingHR: 50,
                                           diag: { lines.append($0) }, tables: tables))
        XCTAssertEqual(lines.last, "effort method: edwards (fallback: invalid HRmax/resting HR)")
    }

    func testNoDataStaysUnknownWithoutIndependentFallback() {
        var lines: [String] = []
        XCTAssertNil(DayStrainScorer.score([], maxHR: 185, restingHR: 50,
                                           diag: { lines.append($0) }, tables: tables))
        XCTAssertEqual(lines, ["effort method: local tables (no usable HR)"])
    }

    // MARK: The Aura day scale

    private func day(peak: Int, rest: Int = 62, seconds: Int = 3_600) -> [HRSample] {
        (0..<seconds).map { HRSample(ts: 1_780_000_000 + $0, bpm: $0 < 300 ? peak : rest) }
    }

    func testAQuietDayIsNotZeroAndAHardDayReadsHigher() throws {
        let quiet = try XCTUnwrap(DayStrainScorer.auraDayValue(day(peak: 112), maxHR: 186, restingHR: 63))
        let hard = try XCTUnwrap(DayStrainScorer.auraDayValue(day(peak: 162), maxHR: 186, restingHR: 63))
        XCTAssertGreaterThan(quiet, 0)
        XCTAssertGreaterThan(hard, quiet)
    }

    /// An all-day raised heart rate counts, not only the peak.
    func testAHigherMeanReadsHigher() throws {
        let calm = try XCTUnwrap(DayStrainScorer.auraDayValue(day(peak: 130, rest: 65), maxHR: 186, restingHR: 60))
        let busy = try XCTUnwrap(DayStrainScorer.auraDayValue(day(peak: 130, rest: 85), maxHR: 186, restingHR: 60))
        XCTAssertGreaterThan(busy, calm)
    }

    /// 1 Nov 2026: 24 minutes of wear at 70-90 bpm, plus estimated gap readings of 206 bpm, scored 74.7.
    func testAFewBadReadingsOnAShortWearStayLow() throws {
        var hr = (0..<1_442).map { HRSample(ts: 1_780_000_000 + $0, bpm: 70 + $0 % 21) }
        hr += (0..<5).map { HRSample(ts: 1_780_000_000 - 600 + $0, bpm: 206) }
        hr += (0..<4).map { HRSample(ts: 1_780_000_000 + 2_000 + $0, bpm: 206) }
        let value = try XCTUnwrap(DayStrainScorer.auraDayValue(hr, maxHR: 186, restingHR: 60))
        XCTAssertLessThan(value * 21 / 100, 1.5)
    }

    func testASpikeInsideADayChangesNothing() throws {
        var hr = day(peak: 110)
        hr[1_000] = HRSample(ts: hr[1_000].ts, bpm: 208)
        let plain = try XCTUnwrap(DayStrainScorer.auraDayValue(day(peak: 110), maxHR: 186, restingHR: 63))
        XCTAssertEqual(try XCTUnwrap(DayStrainScorer.auraDayValue(hr, maxHR: 186, restingHR: 63)), plain, accuracy: 0.1)
    }

    /// The same heart rate counts for more the longer it was worn.
    func testAFullDayReadsHigherThanAShortWear() throws {
        let full = (0..<86_400).map { HRSample(ts: 1_780_000_000 + $0, bpm: 75) }
        let short = Array(full.prefix(3_600))
        XCTAssertGreaterThan(try XCTUnwrap(DayStrainScorer.auraDayValue(full, maxHR: 186, restingHR: 60)),
                             try XCTUnwrap(DayStrainScorer.auraDayValue(short, maxHR: 186, restingHR: 60)))
    }

    /// A source reading every five minutes, worn all day, is a full day like a strap's.
    func testAFullDayAtALowSampleRateReadsLikeAFullDay() throws {
        let strap = (0..<86_400).map { HRSample(ts: 1_780_000_000 + $0, bpm: 75) }
        let sparse = stride(from: 0, to: 86_400, by: 300).map { HRSample(ts: 1_780_000_000 + $0, bpm: 75) }
        XCTAssertEqual(try XCTUnwrap(DayStrainScorer.auraDayValue(sparse, maxHR: 186, restingHR: 60)),
                       try XCTUnwrap(DayStrainScorer.auraDayValue(strap, maxHR: 186, restingHR: 60)), accuracy: 0.5)
    }

    /// The Aura scale leaves sessions out, so they add. An installed model's day already holds them, so they only hold it up.
    func testWorkoutsAddOnlyToADayThatLeftThemOut() throws {
        XCTAssertEqual(DayStrainScorer.holding(50, workouts: [40], method: .edwards, tables: tables), 50)
        XCTAssertEqual(DayStrainScorer.holding(30, workouts: [40], method: .edwards, tables: tables), 40)
        XCTAssertGreaterThan(try XCTUnwrap(DayStrainScorer.holding(50, workouts: [40], method: .edwards, tables: nil)), 50)
    }

    /// A reading above the maximum cannot score past it.
    func testThePeakStopsAtTheMaximum() throws {
        let over = (0..<86_400).map { HRSample(ts: 1_780_000_000 + $0, bpm: 60) }
            + (0..<600).map { HRSample(ts: 1_780_100_000 + $0, bpm: 230) }
        let top = (0..<86_400).map { HRSample(ts: 1_780_000_000 + $0, bpm: 60) }
            + (0..<600).map { HRSample(ts: 1_780_100_000 + $0, bpm: 186) }
        XCTAssertEqual(try XCTUnwrap(DayStrainScorer.auraDayValue(over, maxHR: 186, restingHR: 60)),
                       try XCTUnwrap(DayStrainScorer.auraDayValue(top, maxHR: 186, restingHR: 60)), accuracy: 1)
    }

    func testPublicBuildsUseTheScaleAndRestingBelowItReadsZero() throws {
        var lines: [String] = []
        let hr = day(peak: 130, seconds: 1_000)
        let value = DayStrainScorer.score(hr, maxHR: 186, restingHR: 63, diag: { lines.append($0) }, day: "d", tables: nil)
        XCTAssertEqual(lines.last, "effort method: aura day scale (tables absent)")
        XCTAssertEqual(value, DayStrainScorer.auraDayValue(hr, maxHR: 186, restingHR: 63))
        XCTAssertEqual(try XCTUnwrap(DayStrainScorer.auraDayValue(day(peak: 70), maxHR: 186, restingHR: 63)), 0)
    }

    func testSessionsAddAndNeverReadBelowTheHardest() throws {
        XCTAssertEqual(DayStrainScorer.adding(20, workouts: []), 20)
        XCTAssertEqual(DayStrainScorer.adding(20, workouts: [nil]), 20)
        let one = try XCTUnwrap(DayStrainScorer.adding(20, workouts: [30]))
        let two = try XCTUnwrap(DayStrainScorer.adding(20, workouts: [30, 30]))
        XCTAssertGreaterThanOrEqual(one, 30)
        XCTAssertGreaterThan(two, one)
        XCTAssertLessThan(try XCTUnwrap(DayStrainScorer.adding(99, workouts: [99, 99])), 100)
        XCTAssertEqual(try XCTUnwrap(DayStrainScorer.adding(nil, workouts: [40])), 40, accuracy: 0.05)
    }

    /// Adding a session later reads the same as having both from the start.
    func testAddingLaterDoesNotStack() throws {
        let first = try XCTUnwrap(DayStrainScorer.adding(25, workouts: [30]))
        let later = try XCTUnwrap(DayStrainScorer.adding(first, workouts: [20], counted: [30]))
        let together = try XCTUnwrap(DayStrainScorer.adding(25, workouts: [30, 20]))
        XCTAssertEqual(later, together, accuracy: 1)
    }

    func testWomenTakeThePublishedPair() {
        XCTAssertEqual(StrainScorer.banisterScale(forB: StrainScorer.banisterBWomen), 0.86)
        XCTAssertEqual(StrainScorer.banisterScale(forB: StrainScorer.banisterBMen), 0.64)
    }
}
