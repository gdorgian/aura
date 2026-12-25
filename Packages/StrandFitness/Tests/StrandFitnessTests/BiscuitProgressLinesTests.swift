import XCTest
@testable import StrandFitness

/// Biscuit's progression lines: which one, and the caps (one tempting line and one streak line a day, three dismissals
/// in a row → three quiet days, never training talk on a red or ill day, never a weight trophy).
final class BiscuitProgressLinesTests: XCTestCase {
    private typealias L = BiscuitProgressLines
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// 2026-12-17 at `hour`, `days` later.
    private func at(_ hour: Int, days: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 17 + days, hour: hour))!
    }

    private func p(_ id: String, _ value: Double, tier: Int = 0) -> TrophyProgress {
        TrophyProgress(trophy: TrophyCatalog.named(id)!, value: value, crossed: Array(repeating: Date(timeIntervalSince1970: 0), count: tier))
    }

    private func inputs(_ hour: Int, days: Int = 0, trophies: [TrophyProgress] = [], waiting: [RewardChest.Tier] = [],
                        streak: Int = 12, best: Int = 12, atRisk: Bool = false, restDay: Bool = false) -> L.Inputs {
        L.Inputs(now: at(hour, days: days), trophies: trophies, pinned: nil, waiting: waiting, streak: streak, best: best,
                 atRisk: atRisk, restDay: restDay)
    }

    // MARK: Which line

    func testMorningNamesTheNearestPrizeAndItsChest() {
        let line = L.pick(inputs(9, trophies: [p("full-nights", 120, tier: 1), p("show-up", 2)]), state: .init(), calendar: cal)
        XCTAssertEqual(line?.kind, .prize)
        XCTAssertEqual(line?.trophy?.id, "full-nights")
        XCTAssertEqual(line?.chest, .rare, "Tier II pays a rare chest")
    }

    func testAWaitingChestIsTeasedAfterTheMorning() {
        let line = L.pick(inputs(14, trophies: [p("full-nights", 120, tier: 1)], waiting: [.common, .epic]), state: .init(), calendar: cal)
        XCTAssertEqual(line?.kind, .chest)
        XCTAssertEqual(line?.chest, .epic)
    }

    func testATemptNeedsTheLastStep() {
        XCTAssertNil(L.pick(inputs(14, trophies: [p("full-nights", 100, tier: 1)]), state: .init(), calendar: cal))
        XCTAssertEqual(L.pick(inputs(14, trophies: [p("full-nights", 120, tier: 1)]), state: .init(), calendar: cal)?.kind, .tempt)
    }

    func testTheStreakIsPushedOnlyInTheEvening() {
        XCTAssertNil(L.pick(inputs(17, atRisk: true), state: .init(), calendar: cal))
        let line = L.pick(inputs(18, atRisk: true), state: .init(), calendar: cal)
        XCTAssertEqual(line?.kind, .streakAtRisk)
        XCTAssertEqual(line?.streak, 12)
    }

    func testTheStreakComesBeforeATempt() {
        let line = L.pick(inputs(19, trophies: [p("full-nights", 120, tier: 1)], atRisk: true), state: .init(), calendar: cal)
        XCTAssertEqual(line?.kind, .streakAtRisk)
    }

    func testAfterABreakTheKindLine() {
        let line = L.pick(inputs(10, streak: 1, best: 41), state: .init(), calendar: cal)
        XCTAssertEqual(line?.kind, .comeback)
        XCTAssertEqual(line?.best, 41)
        XCTAssertNil(L.pick(inputs(10, trophies: [], streak: 1, best: 1), state: .init(), calendar: cal),
                     "a first run has no best to go back to")
    }

    func testNothingAtNight() {
        XCTAssertNil(L.pick(inputs(23, atRisk: true), state: .init(), calendar: cal))
        XCTAssertNil(L.pick(inputs(5, streak: 1, best: 41), state: .init(), calendar: cal))
    }

    // MARK: Guard rails

    func testARedDayNeverTalksTraining() {
        let trophies = [p("show-up", 11), p("big-days", 8)]
        XCTAssertEqual(L.pick(inputs(9, trophies: trophies), state: .init(), calendar: cal)?.trophy?.id, "show-up")
        XCTAssertNil(L.pick(inputs(9, trophies: trophies, restDay: true), state: .init(), calendar: cal))
        let rest = L.pick(inputs(9, trophies: trophies + [p("full-nights", 12)], restDay: true), state: .init(), calendar: cal)
        XCTAssertEqual(rest?.trophy?.id, "full-nights", "rest counts today")
    }

    func testNeverAWeightTrophy() {
        let line = L.pick(inputs(14, trophies: [p("on-record", 7), p("own-weight", 0.9)]), state: .init(), calendar: cal)
        XCTAssertNil(line)
    }

    // MARK: Caps

    func testOneTemptingLineAndOneStreakLineADay() {
        var state = L.State()
        let tempt = inputs(14, trophies: [p("full-nights", 120, tier: 1)])
        let first = L.pick(tempt, state: state, calendar: cal)!
        L.shown(first, state: &state, now: tempt.now, calendar: cal)
        XCTAssertNil(L.pick(inputs(15, trophies: [p("full-nights", 120, tier: 1)], waiting: [.rare]), state: state, calendar: cal),
                     "the chest tease shares the tempting slot")
        let risk = inputs(19, trophies: [p("full-nights", 120, tier: 1)], atRisk: true)
        let push = L.pick(risk, state: state, calendar: cal)
        XCTAssertEqual(push?.kind, .streakAtRisk, "the streak has its own slot")
        L.shown(push!, state: &state, now: risk.now, calendar: cal)
        XCTAssertNil(L.pick(inputs(20, atRisk: true), state: state, calendar: cal))
        XCTAssertEqual(L.pick(inputs(14, days: 1, trophies: [p("full-nights", 120, tier: 1)]), state: state, calendar: cal)?.kind, .tempt,
                       "a new day, a new slot")
    }

    func testThreeDismissalsInARowMeanThreeQuietDays() {
        var state = L.State()
        for _ in 0..<2 { L.dismissed(state: &state, now: at(14), calendar: cal) }
        XCTAssertNil(state.quietUntil)
        L.dismissed(state: &state, now: at(14), calendar: cal)
        let tempt = [p("full-nights", 120, tier: 1)]
        XCTAssertNil(L.pick(inputs(14, days: 2, trophies: tempt, atRisk: true), state: state, calendar: cal))
        XCTAssertNil(L.pick(inputs(19, days: 2, trophies: tempt, atRisk: true), state: state, calendar: cal))
        XCTAssertNotNil(L.pick(inputs(14, days: 3, trophies: tempt), state: state, calendar: cal))
    }

    func testALineLeftToRunBreaksTheRow() {
        var state = L.State()
        L.dismissed(state: &state, now: at(14), calendar: cal)
        L.dismissed(state: &state, now: at(14), calendar: cal)
        L.lapsed(state: &state)
        L.dismissed(state: &state, now: at(14), calendar: cal)
        XCTAssertNil(state.quietUntil)
    }
}
