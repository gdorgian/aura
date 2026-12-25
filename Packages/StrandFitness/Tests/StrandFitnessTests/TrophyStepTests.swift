import XCTest
@testable import StrandFitness

/// Steps between tiers: four equal steps per gap, small banners with no chest.
final class TrophyStepTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func day(_ n: Int, hour: Int = 9) -> Date {
        cal.date(byAdding: .hour, value: n * 24 + hour, to: cal.date(from: DateComponents(year: 2026, month: 10, day: 5))!)!
    }

    /// Show Up: Tier I 12, Tier II 150, so steps at 3, 6, 9, then 46.5, 81, 115.5.
    private let showUp = TrophyCatalog.named("show-up")!

    func testEachGapIsCutIntoFourStepsWithTheirDates() {
        let p = TrophyEngine.progress(showUp, events: (0..<50).map { TrophyEvent(date: day($0)) }, calendar: cal)
        XCTAssertEqual(p.steps.map(\.id), ["show-up.1.1", "show-up.1.2", "show-up.1.3", "show-up.2.1"])
        XCTAssertEqual(p.steps.map(\.date), [day(2), day(5), day(8), day(46)])
        XCTAssertEqual(p.tier, 1)
        XCTAssertEqual(p.step, 1)
        XCTAssertEqual(TrophyProgress.stepsPerTier, 4)
    }

    func testStepIsZeroToThreeAndZeroAtTheTop() {
        func step(_ n: Int) -> Int { TrophyEngine.progress(showUp, events: (0..<n).map { TrophyEvent(date: day($0)) }, calendar: cal).step }
        XCTAssertEqual([0, 2, 3, 6, 9, 11, 12].map(step), [0, 0, 1, 2, 3, 3, 0])
        let top = TrophyEngine.progress(showUp, events: [TrophyEvent(date: day(0), amount: 1)] + (0..<1_500).map { TrophyEvent(date: day($0)) },
                                        calendar: cal)
        XCTAssertNil(top.next)
        XCTAssertEqual(top.step, 0)
        let first = TrophyEngine.progress(TrophyCatalog.named("first-night")!, events: [TrophyEvent(date: day(0))], calendar: cal)
        XCTAssertTrue(first.steps.isEmpty, "a one-tier trophy has no steps")
    }

    func testABannerADayPerTrophyTheTierWinsAndLateHistoryIsQuiet() {
        // Three steps in one day: one banner, the highest.
        let steps = [ProgressStep(trophy: "show-up", tier: 1, step: 1, date: day(10)),
                     ProgressStep(trophy: "show-up", tier: 1, step: 2, date: day(10, hour: 12)),
                     ProgressStep(trophy: "tonnage", tier: 1, step: 1, date: day(10)),
                     ProgressStep(trophy: "iron-diary", tier: 2, step: 1, date: day(10)),
                     ProgressStep(trophy: "full-nights", tier: 1, step: 1, date: day(2))]
        // Iron Diary's tier was crossed by the same event: its moment wins.
        let awards = [ProgressAward(id: "iron-diary.1", date: day(10))]
        let b = ProgressRules.stepBanners(steps, awards: awards, seen: [], lastEvaluated: day(9), calendar: cal)
        XCTAssertEqual(Set(b.map(\.id)), ["show-up.1.2", "tonnage.1.1"])
        XCTAssertFalse(b.contains { $0.step.trophy == "full-nights" }, "dated before the last run: saved quietly")
    }

    func testAStepShownOnceIsNotShownAgain() {
        let steps = [ProgressStep(trophy: "show-up", tier: 1, step: 1, date: day(10)),
                     ProgressStep(trophy: "show-up", tier: 1, step: 2, date: day(11))]
        let first = ProgressRules.stepBanners(steps, awards: [], seen: [], lastEvaluated: day(9), calendar: cal)
        XCTAssertEqual(first.map(\.id), ["show-up.1.1", "show-up.1.2"])
        let again = ProgressRules.stepBanners(steps, awards: [], seen: Set(first.map(\.id)), lastEvaluated: day(9), calendar: cal)
        XCTAssertTrue(again.isEmpty)
    }
}
