#if os(iOS)
import XCTest
import StrandAnalytics
import StrandDesign
import WhoopStore
@testable import NOOP_Staging

/// The production Day, Effort and Trends screens print their figures through these helpers, so the
/// rules each sentence relies on are pinned here.
final class NoopDayRecordTests: XCTestCase {

    private func reading(key: String, value: Double?, band: VitalBands.Band,
                         basis: VitalBands.Basis = .personal, baseline: Double? = nil,
                         spread: Double = 1) -> BodyVitalReading {
        BodyVitalReading(
            key: key, label: key, unit: "", value: value, format: { "\($0)" },
            banding: VitalBands.Result(band: band, basis: basis, nights: 20),
            metricColor: .clear, day: "2026-09-22", source: nil, missingCaption: "",
            personal: baseline.map {
                BaselineState(baseline: $0, spread: spread, nValid: 20, nightsSinceUpdate: 0, status: .trusted)
            })
    }

    func testAVitalWithNoValueIsLeftOut() {
        XCTAssertNil(NoopVital(reading: reading(key: "rhr", value: nil, band: .noData)))
    }

    func testPersonalZoneIsTheBaselinePlusMinusTwoSigma() throws {
        let vital = try XCTUnwrap(NoopVital(reading: reading(key: "rhr", value: 58, band: .inRange, baseline: 60, spread: 2)))
        let reach = VitalBands.sigmaK * Baselines.sigma(BaselineState(baseline: 60, spread: 2, nValid: 20,
                                                                          nightsSinceUpdate: 0, status: .trusted))
        XCTAssertEqual(vital.baseline, 60)
        XCTAssertEqual(vital.low, 60 - reach, accuracy: 1e-9)
        XCTAssertEqual(vital.high, 60 + reach, accuracy: 1e-9)
        XCTAssertEqual(vital.delta, "\u{2212}2 bpm vs baseline")
        XCTAssertTrue(vital.deltaIsGood, "lower resting pulse is the good side")
    }

    func testPopulationZoneHasNoBaselineAndNoDelta() throws {
        let vital = try XCTUnwrap(NoopVital(reading: reading(key: "resp", value: 16.1, band: .inRange, basis: .population)))
        XCTAssertNil(vital.baseline)
        XCTAssertNil(vital.delta)
        XCTAssertEqual(vital.low, 12)
        XCTAssertEqual(vital.high, 20)
    }

    func testSummaryCountsOnlyWhatWasJudged() throws {
        let inZone = try XCTUnwrap(NoopVital(reading: reading(key: "rhr", value: 58, band: .inRange, baseline: 60)))
        let out = try XCTUnwrap(NoopVital(reading: reading(key: "resp", value: 25, band: .outOfRange, basis: .population)))
        XCTAssertEqual(NoopVital.summary([inZone, out]), "One in your normal zone, one outside it")
        XCTAssertEqual(NoopVital.summary([inZone]), "One in your normal zone, none outside it")
        XCTAssertNil(NoopVital.summary([]))
    }

    func testEnergyMinutesReadTheWayTheHTMLWritesThem() {
        XCTAssertEqual(NoopEnergyReading.minutes(4200), "1 h 10 m")
        XCTAssertEqual(NoopEnergyReading.minutes(1440), "24 m")
        XCTAssertEqual(NoopEnergyReading.minutes(-5), "0 m")
    }

    /// Bug report 8 Nov, 03:20, not slept yet: the card read Saturday's whole-day total as the first three
    /// hours of Sunday (280 resting, 1,780 "movement", a forecast "by midnight"), and the dancing after
    /// midnight was missing. The cycle's energy is both days' strap totals, timed from Saturday's midnight.
    func testEnergyAfterMidnightBeforeSleepCoversTheWholeCycle() {
        let calendar = Calendar.current
        let saturday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 7))!
        let now = calendar.date(byAdding: .minute, value: 27 * 60 + 20, to: saturday)!
        func day(_ key: String, _ kcal: Double) -> DailyMetric {
            DailyMetric(day: key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil,
                        exerciseCount: nil, activeKcalEst: kcal)
        }
        let days = [day("2026-11-06", 1900), day("2026-11-07", 2064), day("2026-11-08", 600)]
        let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")

        let summary = NoopCycleDay.energy(days: days, key: "2026-11-07", profile: profile, now: now, sources: .init())
        XCTAssertEqual(summary.totalBurnedSoFar, 2664)
        XCTAssertNil(summary.projectedRangeKcal)

        let reading = NoopEnergyReading.make(summary, confirmed: true, since: saturday, now: now)
        let weekday = saturday.formatted(.dateTime.weekday(.wide))
        XCTAssertEqual(reading?.hero, NoopEnergyReading.grouped(2660))
        XCTAssertEqual(reading?.coverage, "27 of the 27 hours since \(weekday) midnight were measured.")
        XCTAssertEqual(reading?.projection, "No forecast tonight: this day runs until you sleep.")
        XCTAssertEqual(reading?.projectionIsLive, false)
        XCTAssertTrue(reading?.heroNote.hasPrefix("since \(weekday) midnight, sleep included") ?? false)

        // Once the night has come, the day is the calendar's again: one record, timed from midnight.
        let today = NoopCycleDay.energy(days: days, key: "2026-11-08", profile: profile, now: now, sources: .init())
        XCTAssertEqual(today.totalBurnedSoFar, 600)
        let own = NoopEnergyReading.make(today, confirmed: true, since: calendar.startOfDay(for: now), now: now)
        XCTAssertEqual(own?.coverage, "Three of the three hours since midnight were measured.")
    }

    /// A past day is that day alone; it used to add every later day up to today.
    func testPastDayEnergyIsThatDayAlone() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 15))!
        func day(_ key: String, _ kcal: Double) -> DailyMetric {
            DailyMetric(day: key, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil, strain: nil,
                        exerciseCount: nil, activeKcalEst: kcal)
        }
        let days = [day("2026-11-10", 2400), day("2026-11-11", 2600), day("2026-11-12", 2500), day("2026-11-13", 900)]
        let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")
        let past = NoopCycleDay.energy(days: days, key: "2026-11-10", profile: profile, now: now, isPast: true,
                                       sources: .init())
        XCTAssertEqual(past.totalBurnedSoFar, 2400)
    }

    /// An imported day's figure is active energy: its total adds the resting half, never reads it as a total.
    func testImportedActiveEnergyGetsItsRestingHalf() throws {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 15))!
        let row = DailyMetric(day: "2026-11-10", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                              lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil,
                              strain: nil, exerciseCount: nil, activeKcalEst: 500)
        let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")
        let bmr = try XCTUnwrap(Calories.bmrKcalPerDay(profile: profile))
        let imported = NoopCycleDay.energy(days: [row], key: "2026-11-10", profile: profile, now: now, isPast: true,
                                           sources: .init(activeKcalDays: ["2026-11-10"]))
        XCTAssertEqual(imported.activeBurnedSoFar, 500)
        XCTAssertEqual(try XCTUnwrap(imported.totalBurnedSoFar), 500 + bmr, accuracy: 1e-6)
        XCTAssertEqual(DayEnergy.activeKcal(row, sources: .init(activeKcalDays: ["2026-11-10"]), profile: profile), 500)
        // A strap total holds the resting burn of its worn time: worn 12 h, active = total - half the BMR.
        let strap = try XCTUnwrap(DayEnergy.activeKcal(row, sources: .init(wornSecondsByDay: ["2026-11-10": 43_200]),
                                                       profile: profile))
        XCTAssertEqual(strap, max(0, 500 - bmr / 2), accuracy: 1e-6)
        XCTAssertNil(DayEnergy.activeKcal(row, sources: .init(), profile: profile),
                     "without its worn time a strap total cannot be split")
    }

    /// User report 12 Dec: 7 of 17 hours worn. Resting counts for every elapsed hour from the profile;
    /// movement only from the worn hours. The card's words say so.
    func testPartialDayCountsRestingForEveryHour() throws {
        let calendar = Calendar.current
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20))!
        let now = calendar.date(byAdding: .hour, value: 17, to: midnight)!
        let row = DailyMetric(day: "2026-11-20", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                              lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil,
                              strain: nil, exerciseCount: nil, activeKcalEst: 900)
        let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")
        let bmr = try XCTUnwrap(Calories.bmrKcalPerDay(profile: profile))
        let summary = NoopCycleDay.energy(days: [row], key: "2026-11-20", profile: profile, now: now,
                                          sources: .init(wornSecondsByDay: ["2026-11-20": 7 * 3600]))
        XCTAssertEqual(try XCTUnwrap(summary.basalBurnedSoFar), bmr * 17 / 24, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(summary.coverage.overall), 7.0 / 17.0, accuracy: 1e-9)

        let reading = try XCTUnwrap(NoopEnergyReading.make(summary, confirmed: true, since: midnight, now: now))
        XCTAssertEqual(reading.kind, .partial)
        XCTAssertEqual(reading.heroNote, "resting for every hour, movement from the seven hours it saw")
        XCTAssertEqual(reading.coverage, "Seven of the seventeen hours since midnight were measured. The other ten count your resting rate only; movement in them is not in the figure.")
    }

    /// Reported from a WHOOP MG: active calories read 190, then 150, then 188 during one day.
    /// Today's strap total and worn time start at last night's sleep onset (23:00), before the midnight the
    /// day is timed from. With no new data the figure must hold still, and the pre-midnight resting burn
    /// must not count as movement.
    func testTodayActiveEnergyHoldsBetweenSyncs() throws {
        let calendar = Calendar.current
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19))!
        let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")
        let bmr = try XCTUnwrap(Calories.bmrKcalPerDay(profile: profile))
        // Worn from 23:00 to the last sync at 14:00: 15 hours, 200 kcal of movement on top of resting.
        let worn = 15.0 * 3600
        let row = DailyMetric(day: "2026-12-19", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                              lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil, recovery: nil,
                              strain: nil, exerciseCount: nil, activeKcalEst: bmr / 86_400 * worn + 200)
        let sources = DayEnergy.Sources(wornSecondsByDay: ["2026-12-19": worn])
        func active(at hour: Double) throws -> Double {
            let now = midnight.addingTimeInterval(hour * 3600)
            return try XCTUnwrap(NoopCycleDay.energy(days: [row], key: "2026-12-19", profile: profile, now: now,
                                                     sources: sources).activeBurnedSoFar)
        }
        XCTAssertEqual(try active(at: 14), 200, accuracy: 1)
        XCTAssertEqual(try active(at: 14.7), 200, accuracy: 1, "no new data: the figure must not slip")
        XCTAssertEqual(try active(at: 16), 200, accuracy: 1)
    }

    func testStressStepUsesTheStressPageBands() {
        XCTAssertEqual(NoopDayRecord.stressStep(0.4), 0)
        XCTAssertEqual(NoopDayRecord.stressStep(0.99), 0)
        XCTAssertEqual(NoopDayRecord.stressStep(1.6), 1, "1.6 is Medium on the page, so Medium on the tile too")
        XCTAssertEqual(NoopDayRecord.stressStep(1.99), 1)
        XCTAssertEqual(NoopDayRecord.stressStep(2.0), 2)
        XCTAssertEqual(NoopDayRecord.stressStep(9), 2)
        XCTAssertEqual(NoopDayRecord.stressNames.count, 3)
        for level in [0.2, 1.4, 2.5] {
            XCTAssertEqual(NoopDayRecord.stressNames[NoopDayRecord.stressStep(level)], NoopStressPalette.name(level))
        }
    }
}
#endif
