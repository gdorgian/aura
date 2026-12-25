import XCTest
@testable import StrandAnalytics

final class CycleTrackingTests: XCTestCase {
    typealias Flow = CycleTracking.Flow

    private func days(_ start: String, _ count: Int, _ flow: Flow? = .medium) -> [String: Flow?] {
        var out: [String: Flow?] = [:]
        for i in 0..<count { out[CyclePhaseEngine.shiftDay(start, by: i)!] = flow }
        return out
    }

    // MARK: - Periods

    func testNoBleedingNoPeriods() {
        XCTAssertEqual(CycleTracking.periods(bleeding: [:]), [])
    }

    func testConsecutiveDaysAreOnePeriod() {
        let p = CycleTracking.periods(bleeding: days("2026-03-01", 5))
        XCTAssertEqual(p, [.init(start: "2026-03-01", end: "2026-03-05")])
        XCTAssertEqual(p.first?.length, 5)
    }

    /// A day without a log inside a period does not split it; a long gap does.
    func testGapsJoinOrSplit() {
        var b = days("2026-03-01", 2)
        b["2026-03-04"] = .light            // two days after the 2nd: same period
        b.merge(days("2026-03-29", 4)) { a, _ in a }
        let p = CycleTracking.periods(bleeding: b)
        XCTAssertEqual(p, [.init(start: "2026-03-01", end: "2026-03-04"), .init(start: "2026-03-29", end: "2026-04-01")])
    }

    func testSpottingAloneIsNoPeriodButJoinsOne() {
        XCTAssertEqual(CycleTracking.periods(bleeding: ["2026-03-10": .spotting]), [])
        var b = days("2026-03-02", 3)
        b["2026-03-01"] = .spotting
        b["2026-03-05"] = .spotting
        XCTAssertEqual(CycleTracking.periods(bleeding: b), [.init(start: "2026-03-01", end: "2026-03-05")])
    }

    /// A flow left unsaid (Health's "unspecified", the setup's last start) still counts as bleeding.
    func testUnspecifiedFlowCounts() {
        XCTAssertEqual(CycleTracking.periods(bleeding: ["2026-03-01": nil]), [.init(start: "2026-03-01", end: "2026-03-01")])
    }

    func testStartsWithoutFlowBecomeOneDayPeriods() {
        let p = CycleTracking.periods(bleeding: days("2026-03-01", 4), starts: ["2026-03-01", "2026-02-01"])
        XCTAssertEqual(p, [.init(start: "2026-02-01", end: "2026-02-01"), .init(start: "2026-03-01", end: "2026-03-04")])
    }

    func testOpensPeriod() {
        let b = days("2026-03-01", 4)
        XCTAssertTrue(CycleTracking.opensPeriod("2026-03-01", bleeding: b))
        XCTAssertFalse(CycleTracking.opensPeriod("2026-03-02", bleeding: b))
        XCTAssertFalse(CycleTracking.opensPeriod("2026-03-09", bleeding: b))
        XCTAssertFalse(CycleTracking.opensPeriod("2026-03-01", bleeding: ["2026-03-01": .spotting]))
    }

    // MARK: - Status

    private func day(_ base: String, _ n: Int) -> String { CyclePhaseEngine.shiftDay(base, by: n)! }

    /// Periods of 5 days starting at the given offsets from 2026-01-01.
    private func periods(_ offsets: [Int], length: Int = 5) -> [CycleTracking.Period] {
        offsets.map { .init(start: day("2026-01-01", $0), end: day("2026-01-01", $0 + length - 1)) }
    }

    private func status(_ p: [CycleTracking.Period], today: String, hormonal: Bool = false) -> CycleTracking.Status {
        CycleTracking.status(periods: p, today: today, typicalCycle: 28, typicalPeriod: 5, hormonal: hormonal)
    }

    func testNoPeriodNoForecast() {
        let s = status([], today: "2026-03-01")
        XCTAssertNil(s.cycleDay)
        XCTAssertNil(s.phase)
        XCTAssertNil(s.nextPeriod)
        XCTAssertNil(s.paused)
    }

    /// One period: the usual length gives the window, three days either side, never one date.
    func testOnePeriodUsesTheUsualLength() {
        let s = status(periods([0]), today: day("2026-01-01", 10))
        XCTAssertEqual(s.cycleDay, 11)
        XCTAssertEqual(s.phase, .follicular)
        XCTAssertEqual(s.phaseSource, .calendar)
        XCTAssertFalse(s.lengthLearned)
        XCTAssertEqual(s.nextPeriod, .init(earliest: day("2026-01-01", 25), latest: day("2026-01-01", 31)))
        XCTAssertNotEqual(s.nextPeriod?.earliest, s.nextPeriod?.latest)
    }

    func testBleedingDaysAreMenstrual() {
        let s = status(periods([0]), today: day("2026-01-01", 2))
        XCTAssertEqual(s.phase, .menstrual)
        XCTAssertEqual(s.phaseSource, .logged)
    }

    /// Only the first day known (the setup): the usual period length counts as the period.
    func testOnlyStartUsesTheUsualPeriodLength() {
        let p = [CycleTracking.Period(start: "2026-01-01", end: "2026-01-01")]
        XCTAssertEqual(status(p, today: "2026-01-04").phase, .menstrual)
        XCTAssertEqual(status(p, today: "2026-01-07").phase, .follicular)
    }

    func testLearnedLengthNarrowsTheWindow() {
        let s = status(periods([0, 29, 58, 88]), today: day("2026-01-01", 95))
        XCTAssertTrue(s.lengthLearned)
        XCTAssertEqual(s.cycleLength, 29)
        // Spread 1 day: two days either side.
        XCTAssertEqual(s.nextPeriod, .init(earliest: day("2026-01-01", 88 + 27), latest: day("2026-01-01", 88 + 31)))
        XCTAssertEqual(s.phase, .follicular)
    }

    func testHormonalPausesButShowsBleeding() {
        let p = periods([0])
        let bleeding = status(p, today: day("2026-01-01", 1), hormonal: true)
        XCTAssertEqual(bleeding.paused, .hormonal)
        XCTAssertNil(bleeding.nextPeriod)
        XCTAssertEqual(bleeding.phase, .menstrual)
        let between = status(p, today: day("2026-01-01", 12), hormonal: true)
        XCTAssertNil(between.phase)
        XCTAssertNil(between.nextPeriod)
    }

    func testIrregularCyclesPause() {
        let s = status(periods([0, 24, 59, 85]), today: day("2026-01-01", 90))
        XCTAssertEqual(s.paused, .irregular)
        XCTAssertNil(s.nextPeriod)
    }

    func testLatePeriodPausesTheForecast() {
        let s = status(periods([0]), today: day("2026-01-01", 40))
        XCTAssertEqual(s.paused, .late)
        XCTAssertEqual(s.daysLate, 9)
        XCTAssertNil(s.nextPeriod)
    }

    /// A gap too long to be one cycle (a missed log) is left out of the lengths.
    func testImplausibleGapIsNoCycle() {
        XCTAssertEqual(CycleTracking.cycleLengths(periods([0, 28, 120])), [28])
    }

    // MARK: - Body per phase and the luteal shift

    /// Three 28-day cycles: luteal nights 0.3 °C warmer, 3 bpm higher and 10 % lower HRV.
    private func biphasicNights(cycles: Int = 3) -> [CycleTracking.Night] {
        (0..<(28 * cycles)).map { i in
            let luteal = (i % 28) >= 15
            return .init(day: day("2026-01-01", i), tempDev: luteal ? 0.2 : -0.1, rhr: luteal ? 58 : 55, hrv: luteal ? 45 : 50)
        }
    }

    func testBodyByPhaseFindsTheLutealRise() {
        let body = CycleTracking.bodyByPhase(nights: biphasicNights(), periods: periods([0, 28, 56]), typicalCycle: 28, typicalPeriod: 5)
        let luteal = body.first { $0.phase == .luteal }!
        let follicular = body.first { $0.phase == .follicular }!
        XCTAssertGreaterThan(luteal.temp!.delta, 0)
        XCTAssertLessThan(follicular.temp!.delta, 0)
        XCTAssertGreaterThan(luteal.rhr!.delta, 0)
        XCTAssertLessThan(luteal.hrv!.delta, 0)
        XCTAssertGreaterThanOrEqual(luteal.temp!.nights, CycleTracking.minPhaseNights)
    }

    func testNoPeriodsNoBodyByPhase() {
        let body = CycleTracking.bodyByPhase(nights: biphasicNights(), periods: [], typicalCycle: 28, typicalPeriod: 5)
        XCTAssertTrue(body.allSatisfy { $0.temp == nil && $0.rhr == nil && $0.hrv == nil })
    }

    func testLutealShiftIsYourOwn() {
        let shift = CycleTracking.lutealShift(nights: biphasicNights(), periods: periods([0, 28, 56]), typicalCycle: 28, typicalPeriod: 5)
        XCTAssertEqual(shift ?? 0, 0.3, accuracy: 0.001)
        // Too few nights: no shift.
        XCTAssertNil(CycleTracking.lutealShift(nights: Array(biphasicNights().prefix(10)), periods: periods([0]), typicalCycle: 28, typicalPeriod: 5))
    }

    func testLutealShiftsOnlyOnLutealDays() {
        let shifts = CycleTracking.lutealShifts(for: [day("2026-01-01", 60), day("2026-01-01", 78)], nights: biphasicNights(),
                                                periods: periods([0, 28, 56]), typicalCycle: 28, typicalPeriod: 5)
        XCTAssertNil(shifts[day("2026-01-01", 60)])
        XCTAssertEqual(shifts[day("2026-01-01", 78)] ?? 0, 0.3, accuracy: 0.001)
    }

    /// Recovery reads only the warmth above your usual luteal rise; nil shift changes nothing.
    func testRecoveryTempDev() {
        XCTAssertEqual(CycleTracking.recoveryTempDev(0.4, lutealShift: 0.3)!, 0.1, accuracy: 1e-9)
        XCTAssertEqual(CycleTracking.recoveryTempDev(0.2, lutealShift: 0.3), 0)
        XCTAssertEqual(CycleTracking.recoveryTempDev(-0.2, lutealShift: 0.3), -0.2)
        XCTAssertEqual(CycleTracking.recoveryTempDev(0.4, lutealShift: nil), 0.4)
        XCTAssertNil(CycleTracking.recoveryTempDev(nil, lutealShift: 0.3))
    }

    // MARK: - Six-cycle summary

    func testSummaryEmpty() {
        let s = CycleTracking.summary(periods: [])
        XCTAssertTrue(s.cycles.isEmpty)
        XCTAssertNil(s.averageCycle)
        XCTAssertNil(s.spread)
        XCTAssertNil(s.regular)
    }

    func testSummaryOneCycle() {
        let s = CycleTracking.summary(periods: periods([0]))
        XCTAssertEqual(s.cycles.count, 1)
        XCTAssertNil(s.cycles[0].length)
        XCTAssertNil(s.averageCycle)
        XCTAssertEqual(s.averagePeriod, 5)
    }

    func testSummaryKeepsTheLastSix() {
        let starts = [0, 28, 57, 85, 113, 142, 170, 199]
        let s = CycleTracking.summary(periods: periods(starts))
        XCTAssertEqual(s.cycles.count, 7, "the running cycle and six completed")
        XCTAssertNil(s.cycles[0].length)
        XCTAssertEqual(s.cycles[0].start, day("2026-01-01", 199))
        XCTAssertEqual(s.cycles[1].length, 29)
        XCTAssertEqual(s.spread, 1)
        XCTAssertEqual(s.regular, true)
        XCTAssertEqual(s.averageCycle!, 28.5, accuracy: 0.01)
    }

    func testSummaryLeavesUnknownPeriodLengthsOut() {
        let p = [CycleTracking.Period(start: "2026-01-01", end: "2026-01-01")] + periods([28])
        let s = CycleTracking.summary(periods: p)
        XCTAssertNil(s.cycles[1].periodLength)
        XCTAssertEqual(s.averagePeriod, 5)
    }
}
