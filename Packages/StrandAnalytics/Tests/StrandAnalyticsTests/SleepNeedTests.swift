import XCTest
@testable import StrandAnalytics
import WhoopStore

/// SleepNeed — TONIGHT'S sleep need (WHOOP's STRUCTURE, NOOP's baseline, trial-tunable weights).
///
/// Tests pin the recipe and the per-night need: `tonight`'s parts add up, a strain or nap touches
/// only the night after it, and the score reads the same need the ledger measured the night against.
final class SleepNeedTests: XCTestCase {

    // MARK: strain add-on

    func testStrainAddOnRampsAboveTheFloorOnly() {
        XCTAssertEqual(SleepNeed.strainAddOn(strain: nil), 0)        // no data → no guess
        XCTAssertEqual(SleepNeed.strainAddOn(strain: 10), 0)         // clamped at the floor
        XCTAssertEqual(SleepNeed.strainAddOn(strain: 30), 0)         // AT the floor: still zero
        XCTAssertEqual(SleepNeed.strainAddOn(strain: 65),
                       SleepNeed.strainAddOnCapMinutes * (65.0 - 30.0) / 70.0, accuracy: 1e-12)
        XCTAssertEqual(SleepNeed.strainAddOn(strain: 100), SleepNeed.strainAddOnCapMinutes)
        XCTAssertEqual(SleepNeed.strainAddOn(strain: 400), SleepNeed.strainAddOnCapMinutes, "clamped from above too")
    }

    // MARK: repayment reads the ledger's balance, never re-carries it

    func testRepaymentIsTheLedgerBalanceAtFullShareAndCapped() {
        // Balance −90 → 90 owed, uncapped share of 1.0 → 90.
        let t = SleepNeed.tonight(baseMinutes: 480, strain: 65, ledgerDebtBalanceMin: -90)
        XCTAssertEqual(t.repaymentMin, 90, accuracy: 1e-12)
        // A heavy balance is CAPPED, not compounded: −300 → 120, NOT 300.
        XCTAssertEqual(SleepNeed.tonight(baseMinutes: 480, strain: 65, ledgerDebtBalanceMin: -300)
            .repaymentMin, SleepNeed.maxRepaymentMinutes, accuracy: 1e-12)
        // The ledger never reports a surplus, but a positive balance still owes nothing —
        // and must never REDUCE the need (that would move the reference).
        XCTAssertEqual(SleepNeed.tonight(baseMinutes: 480, strain: 65, ledgerDebtBalanceMin: 40)
            .repaymentMin, 0, accuracy: 1e-12)
        XCTAssertEqual(SleepNeed.tonight(baseMinutes: 480, strain: 65, ledgerDebtBalanceMin: nil)
            .repaymentMin, 0, accuracy: 1e-12, "nil ledger (unscored) owes nothing")
    }

    // MARK: the strain term of one night's recipe

    func testRaisingStrainLeavesRepaymentUntouchedAndMovesOnlyTheAddOn() {
        // Sleep and ledger fixed, yesterday's effort 30 → 100: repayment identical, total rises
        // by exactly the add-on (60 − 0).
        let quiet = SleepNeed.tonight(baseMinutes: 480, strain: 30, ledgerDebtBalanceMin: -90, napMinutesNotInLedger: 15)
        let hard = SleepNeed.tonight(baseMinutes: 480, strain: 100, ledgerDebtBalanceMin: -90, napMinutesNotInLedger: 15)
        XCTAssertEqual(hard.repaymentMin, quiet.repaymentMin, accuracy: 1e-12)
        XCTAssertEqual(hard.totalMin - quiet.totalMin,
                       SleepNeed.strainAddOn(strain: 100) - SleepNeed.strainAddOn(strain: 30), accuracy: 1e-12)
        XCTAssertEqual(hard.strainAddOnMin, SleepNeed.strainAddOnCapMinutes, accuracy: 1e-12)
        XCTAssertEqual(quiet.strainAddOnMin, 0, accuracy: 1e-12)
    }

    // MARK: nap credit covers only the not-yet-ledgered naps

    func testTotalSubtractsNapCreditAndFloorsAtZero() {
        // 480 base + 30 add-on + 90 repayment − 20 naps = 580.
        XCTAssertEqual(SleepNeed.tonight(baseMinutes: 480, strain: 65, ledgerDebtBalanceMin: -90,
                                         napMinutesNotInLedger: 20).totalMin, 580, accuracy: 1e-12)
        // Naps can't push the number negative: an absurd nap total floors at 0 (never −minutes).
        // nap > the whole need still leaves the wearer owed THE NIGHT's remainder at zero,
        // which honestly reads ahead of a negative.
        XCTAssertEqual(SleepNeed.tonight(baseMinutes: 480, strain: 30, ledgerDebtBalanceMin: 0,
                                         napMinutesNotInLedger: 900).totalMin, 0, accuracy: 1e-12)
        // A malformed negative nap total is ignored, like `SleepDebt.creditedSleepMin` does.
        XCTAssertEqual(SleepNeed.tonight(baseMinutes: 480, strain: 30, ledgerDebtBalanceMin: 0,
                                         napMinutesNotInLedger: -5).napCreditMin, 0, accuracy: 1e-12)
    }

    // MARK: per-night need

    func testAdjustmentReadsTheDayBeforeOnly() {
        let adjust = SleepNeed.nightAdjustments(strainByDay: ["2026-06-01": 100],
                                                napMinByDay: ["2026-06-01": 20, "2026-06-03": 30])
        XCTAssertEqual(adjust["2026-06-02"] ?? 0, 40, accuracy: 1e-9)   // 60 add-on − 20 nap
        XCTAssertNil(adjust["2026-06-01"])
        XCTAssertNil(adjust["2026-06-03"], "a gap lends nothing to the night after it")
        XCTAssertEqual(adjust["2026-06-04"] ?? 0, -30, accuracy: 1e-9)
        XCTAssertEqual(SleepNeed.nightAdjustments(strainByDay: ["2026-12-31": 100])["2027-01-01"] ?? 0, 60, accuracy: 1e-9)
    }

    func testStrainRaisesTheNextNightsDebtAndLowQuietDayChangesNothing() {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 480), ("2026-06-02", 480)]
        let quiet = SleepNeed.nightAdjustments(strainByDay: ["2026-06-01": 30])
        XCTAssertEqual(SleepDebt.ledger(series: series, needHours: 8, adjustMinByDay: quiet).balanceMin, 0)
        let hard = SleepNeed.nightAdjustments(strainByDay: ["2026-06-01": 100])
        XCTAssertEqual(SleepDebt.ledger(series: series, needHours: 8, adjustMinByDay: hard).balanceMin, -33, accuracy: 1e-9)
    }

    func testNapLowersTheFollowingNightNotTheOneBeforeIt() {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 420), ("2026-06-02", 420)]
        let adjust = SleepNeed.nightAdjustments(strainByDay: [:], napMinByDay: ["2026-06-01": 60])
        let oneNight = SleepDebt.ledger(series: [series[0]], needHours: 8, adjustMinByDay: adjust)
        XCTAssertEqual(oneNight.balanceMin, -33, accuracy: 1e-9, "the night before the nap is unchanged")
        let two = SleepDebt.ledger(series: series, needHours: 8, adjustMinByDay: adjust)
        XCTAssertEqual(two.balanceMin, -18.2, accuracy: 0.05)   // 0.55 × (480 − 60 + 33 − 420)
    }

    func testNightNeedAddsCarriedDebtWithTheRepaymentCap() {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 420), ("2026-06-02", 480), ("2026-06-03", nil)]
        let need = SleepNeed.nightNeedHours(series: series, baseMinutes: 480, adjustMinByDay: [:])
        XCTAssertEqual(need["2026-06-01"] ?? 0, 8, accuracy: 1e-9, "the first night carries nothing")
        XCTAssertEqual(need["2026-06-02"] ?? 0, (480 + 33) / 60, accuracy: 1e-9)
        XCTAssertNil(need["2026-06-03"], "a night with no sleep has no need entry")
        let heavy = SleepNeed.nightNeedHours(series: [("2026-06-01", 60), ("2026-06-02", 480)],
                                             baseMinutes: 480, adjustMinByDay: [:])
        XCTAssertEqual(heavy["2026-06-02"] ?? 0, (480 + SleepNeed.maxRepaymentMinutes) / 60, accuracy: 1e-9)
    }

    func testShownScoreUsesTheNightsOwnNeed() {
        let before = AnalyticsEngine.Rest.personal
        defer { AnalyticsEngine.Rest.personal = before }
        let day = DailyMetric(day: "2026-06-02", totalSleepMin: 450, efficiency: 0.9, deepMin: 80,
                            remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                            recovery: nil, strain: nil, exerciseCount: nil)
        AnalyticsEngine.Rest.personal = .init(needHours: 7.5, consistency: 0.8)
        let base = AnalyticsEngine.Rest.shownComposite(daily: day) ?? 0
        AnalyticsEngine.Rest.personal = .init(needHours: 7.5, consistency: 0.8, nightNeedHoursByDay: ["2026-06-02": 9])
        let raised = AnalyticsEngine.Rest.shownComposite(daily: day) ?? 0
        XCTAssertEqual(base - raised, 50 * (1 - 7.5 / 9), accuracy: 0.01)
        XCTAssertEqual(AnalyticsEngine.Rest.shownLine(daily: day),
                       "rest shown day=2026-06-02 composite=\(raised) baseNeedH=7.5 nightNeedH=9.0")
    }

    /// A night is scored with its own regularity, not the pass-wide one that holds later nights.
    func testShownScoreUsesTheNightsOwnRegularity() {
        let before = AnalyticsEngine.Rest.personal
        defer { AnalyticsEngine.Rest.personal = before }
        let day = DailyMetric(day: "2026-06-02", totalSleepMin: 450, efficiency: 0.9, deepMin: 80,
                            remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                            recovery: nil, strain: nil, exerciseCount: nil)
        AnalyticsEngine.Rest.personal = .init(needHours: 7.5, consistency: 0.9,
                                              nightConsistencyByDay: ["2026-06-02": 0.4])
        let own = AnalyticsEngine.Rest.shownComposite(daily: day)
        XCTAssertEqual(own, AnalyticsEngine.Rest.composite(daily: day, needHours: 7.5, consistency: 0.4))
        XCTAssertNotEqual(own, AnalyticsEngine.Rest.composite(daily: day, needHours: 7.5, consistency: 0.9))
        let other = DailyMetric(day: "2026-06-03", totalSleepMin: 450, efficiency: 0.9, deepMin: 80,
                                remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                                recovery: nil, strain: nil, exerciseCount: nil)
        XCTAssertEqual(AnalyticsEngine.Rest.shownComposite(daily: other),
                       AnalyticsEngine.Rest.composite(daily: other, needHours: 7.5, consistency: 0.9),
                       "a night without its own figure keeps the pass-wide one")
    }

    /// A night with its own base reads it, in its need and in the debt carried into it; others keep the run's base.
    func testANightReadsItsOwnBase() {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 420), ("2026-06-02", 420), ("2026-06-03", 420)]
        let shared = SleepNeed.nightNeedHours(series: series, baseMinutes: 480, adjustMinByDay: [:])
        let own = SleepNeed.nightNeedHours(series: series, baseMinutes: 480, adjustMinByDay: [:],
                                           baseMinutesByDay: ["2026-06-03": 420])
        XCTAssertEqual(own["2026-06-01"], shared["2026-06-01"])
        XCTAssertEqual(own["2026-06-02"], shared["2026-06-02"])
        // At a 7 h base the two 7 h nights before it owe nothing, so the night needs exactly 7 h.
        XCTAssertEqual(try XCTUnwrap(own["2026-06-03"]), 7, accuracy: 1e-9)
        XCTAssertGreaterThan(try XCTUnwrap(shared["2026-06-03"]), 8, "at 8 h the same nights carried a debt")
    }

    // MARK: the coming night's plan

    /// Twenty nights, some short, one missing, with strain and naps on a few days.
    private static let planSeries: [(day: String, totalSleepMin: Double?)] = (1...20).map { day in
        (String(format: "2026-06-%02d", day), day == 9 ? nil : Double([400, 430, 470, 380, 500][day % 5]))
    }
    private static let planAdjust = SleepNeed.nightAdjustments(
        strainByDay: ["2026-06-05": 80, "2026-06-14": 100, "2026-06-19": 65, "2026-06-20": 45],
        napMinByDay: ["2026-06-12": 25, "2026-06-20": 30])

    /// The plan made before a night equals the need the night is scored with once it is in, for every night.
    func testPlannedNeedEqualsTheScoredNightNeed() throws {
        let scored = SleepNeed.nightNeedHours(series: Self.planSeries, baseMinutes: 480, adjustMinByDay: Self.planAdjust)
        for row in Self.planSeries where (row.totalSleepMin ?? 0) > 0 {
            let before = Self.planSeries.filter { $0.day < row.day }
            let planned = SleepNeed.plannedNightNeedMinutes(night: row.day, series: before, baseMinutes: 480,
                                                            adjustMinByDay: Self.planAdjust)
            XCTAssertEqual(planned, try XCTUnwrap(scored[row.day]) * 60, accuracy: 1e-9, row.day)
            // Rows after the night (and the night itself) never reach its plan.
            XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: row.day, series: Self.planSeries, baseMinutes: 480,
                                                             adjustMinByDay: Self.planAdjust),
                           planned, accuracy: 1e-9, row.day)
        }
        // A night's own base (the 90 days before it) gives the same agreement.
        let own = SleepNeed.nightNeedHours(series: Self.planSeries, baseMinutes: 480, adjustMinByDay: Self.planAdjust,
                                           baseMinutesByDay: ["2026-06-20": 500])
        XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: "2026-06-20", series: Self.planSeries, baseMinutes: 500,
                                                         adjustMinByDay: Self.planAdjust),
                       try XCTUnwrap(own["2026-06-20"]) * 60, accuracy: 1e-9)
    }

    /// The coming night is planned from the debt of the nights before it, at the scored nights' cap.
    func testPlannedNeedCarriesTheDebtWithTheCap() {
        let fine: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 480), ("2026-06-02", 480)]
        XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: fine, baseMinutes: 480,
                                                         adjustMinByDay: [:]), 480, accuracy: 1e-9)
        let short: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 480), ("2026-06-02", 420)]
        XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: short, baseMinutes: 480,
                                                         adjustMinByDay: [:]), 480 + 33, accuracy: 1e-9)
        let heavy: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 60), ("2026-06-02", 60)]
        XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: heavy, baseMinutes: 480,
                                                         adjustMinByDay: [:]),
                       480 + SleepNeed.maxRepaymentMinutes, accuracy: 1e-9)
    }

    /// Today's Effort raises the coming night by the scored add-on: nothing to 30, half at 65, the cap at 100.
    func testPlannedNeedFollowsTodaysEffort() {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 480), ("2026-06-02", 480)]
        func plan(_ effort: Double) -> Double {
            SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: series, baseMinutes: 480,
                                              adjustMinByDay: SleepNeed.nightAdjustments(strainByDay: ["2026-06-02": effort]))
        }
        XCTAssertEqual(plan(0), 480, accuracy: 1e-9)
        XCTAssertEqual(plan(30), 480, accuracy: 1e-9)
        XCTAssertEqual(plan(65), 480 + 30, accuracy: 1e-9)
        XCTAssertEqual(plan(100), 480 + 60, accuracy: 1e-9)
    }

    /// Today's naps lower the coming night; yesterday's do not.
    func testPlannedNeedCreditsTodaysNaps() {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 480), ("2026-06-02", 480)]
        let today = SleepNeed.nightAdjustments(strainByDay: [:], napMinByDay: ["2026-06-02": 45])
        XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: series, baseMinutes: 480,
                                                         adjustMinByDay: today), 435, accuracy: 1e-9)
        let yesterday = SleepNeed.nightAdjustments(strainByDay: [:], napMinByDay: ["2026-06-01": 45])
        XCTAssertEqual(SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: series, baseMinutes: 480,
                                                         adjustMinByDay: yesterday), 480, accuracy: 1e-9)
    }

    /// A need set by hand is the base: strain and debt still go on top, as on a scored night.
    func testPlannedNeedOnAHandSetBaseStillAddsStrainAndDebt() throws {
        let series: [(day: String, totalSleepMin: Double?)] = [("2026-06-01", 420), ("2026-06-02", 360)]
        let adjust = SleepNeed.nightAdjustments(strainByDay: ["2026-06-02": 100])
        let planned = SleepNeed.plannedNightNeedMinutes(night: "2026-06-03", series: series, baseMinutes: 420,
                                                        adjustMinByDay: adjust)
        // 0.55 × (420 − 360) = 33 owed, + 60 for full effort.
        XCTAssertEqual(planned, 420 + 33 + 60, accuracy: 1e-9)
        let scored = SleepNeed.nightNeedHours(series: series + [("2026-06-03", 420)], baseMinutes: 420, adjustMinByDay: adjust)
        XCTAssertEqual(planned, try XCTUnwrap(scored["2026-06-03"]) * 60, accuracy: 1e-9)
    }

    /// The coming night follows the newest recorded night, and never falls behind the logical day.
    func testComingNightDay() {
        XCTAssertEqual(SleepNeed.comingNightDay(latestNight: "2026-06-02", today: "2026-06-02"), "2026-06-03")
        XCTAssertEqual(SleepNeed.comingNightDay(latestNight: "2026-05-30", today: "2026-06-02"), "2026-06-03",
                       "missed nights do not leave the plan behind")
        XCTAssertEqual(SleepNeed.comingNightDay(latestNight: "2026-06-03", today: "2026-06-02"), "2026-06-04",
                       "a night recorded before 04:00 is already past")
        XCTAssertEqual(SleepNeed.comingNightDay(latestNight: nil, today: "2026-12-31"), "2027-01-01")
    }
}
