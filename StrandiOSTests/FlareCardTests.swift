import StrandAnalytics
import StrandFitness
import SwiftUI
import XCTest
@testable import NOOP_Staging

/// The five cards that come with the theme Flare, in each of their states.
@MainActor
final class FlareCardTests: XCTestCase {
    private func vital(_ key: String, _ value: Double, own: Bool = true, out: Bool = false) throws -> NoopVital {
        try XCTUnwrap(NoopVital(reading: BodyVitalReading(
            key: key, label: key, unit: "", value: value, format: { "\($0)" },
            banding: VitalBands.Result(band: out ? .outOfRange : .inRange, basis: own ? .personal : .population, nights: 20),
            metricColor: .clear, day: "2026-12-24", source: nil, missingCaption: "",
            personal: own ? BaselineState(baseline: 60, spread: 2, nValid: 20, nightsSinceUpdate: 0, status: .trusted) : nil)))
    }

    private let drivers = [ChargeDriver(label: "Heart rate variability", deltaPoints: 25, valueText: "66 ms", baselineText: "", verdict: ""),
                           ChargeDriver(label: "Respiratory rate", deltaPoints: -5, valueText: "16.8 br/min", baselineText: "", verdict: ""),
                           ChargeDriver(label: "Sleep quality", deltaPoints: 2, valueText: "91%", baselineText: "", verdict: "")]

    private func rows(_ reasons: NoopScoreReasons) -> (rows: [NoopScoreReasons.Row], exact: Bool)? {
        if case .reasons(let rows, let exact) = reasons { return (rows, exact) }
        return nil
    }

    // MARK: Why this score

    func testEveryDriverOfTheScoreHasARow() {
        // The labels are the scorer's own: a new one there needs a name here.
        let base = BaselineState(baseline: 60, spread: 5, nValid: 20, nightsSinceUpdate: 0, status: .trusted)
        let all = RecoveryScorer.chargeDrivers(hrv: 80, rhr: 50, resp: 14, hrvBaseline: base, rhrBaseline: base, respBaseline: base, sleepPerf: 0.9, skinTempDev: 0.8)
        XCTAssertEqual(all.count, NoopScoreReasons.Row.Reading.allCases.count)
        for driver in all { XCTAssertNotNil(NoopScoreReasons.Row.Reading(rawValue: driver.label), driver.label) }
    }

    func testPointsAreShownOnlyForTheScoreTheyMade() throws {
        let hrv = try vital("hrv", 66)
        let exact = try XCTUnwrap(rows(NoopScoreReasons(recovery: 78, gap: nil, stored: (78.2, drivers), again: nil, vitals: [hrv])))
        XCTAssertTrue(exact.exact)
        XCTAssertEqual(exact.rows.map(\.points), [25, -5, 2])
        // The wearer's range where it is known, and none for sleep, which is read against one figure for all.
        XCTAssertNotNil(exact.rows[0].usual)
        XCTAssertNil(exact.rows[1].usual)
        XCTAssertNil(exact.rows[2].usual)
        // The stored ones belong to another score: worked out again, and only the direction is told.
        let again = try XCTUnwrap(rows(NoopScoreReasons(recovery: 60, gap: nil, stored: (78, drivers), again: (60.4, drivers), vitals: [])))
        XCTAssertFalse(again.exact)
        XCTAssertEqual(NoopWhyRow.word(25, exact: true), "raised 25")
        XCTAssertEqual(NoopWhyRow.word(-5, exact: true), "lowered 5")
        XCTAssertEqual(NoopWhyRow.word(25, exact: false), "raised")
        XCTAssertEqual(NoopWhyRow.word(-5, exact: false), "lowered")
        XCTAssertEqual(NoopWhyRow.word(0, exact: true), NoopWhyRow.word(0, exact: false))
    }

    func testAScoreFromElsewhereHasNoReasons() {
        XCTAssertEqual(NoopScoreReasons(recovery: 60, gap: nil, stored: nil, again: nil, vitals: []), .unexplained)
        XCTAssertEqual(NoopScoreReasons(recovery: 60, gap: nil, stored: (nil, drivers), again: (30, drivers), vitals: []), .unexplained)
        XCTAssertEqual(NoopScoreReasons(recovery: 60, gap: nil, stored: (60, []), again: nil, vitals: []), .unexplained)
    }

    func testBeforeFourNightsThereIsNoScoreAndNoReason() {
        XCTAssertEqual(NoopScoreReasons(recovery: nil, gap: .calibrating(2), stored: (78, drivers), again: (78, drivers), vitals: []),
                       .learning(nights: 2, needed: Baselines.minNightsSeed))
        XCTAssertEqual(Baselines.minNightsSeed, 4)
        XCTAssertEqual(NoopScoreReasons(recovery: nil, gap: nil, stored: nil, again: nil, vitals: []), .noScore(nil))
        guard case .noScore(.some) = NoopScoreReasons(recovery: nil, gap: .noSleep, stored: nil, again: nil, vitals: []) else { return XCTFail() }
    }

    func testWhyCardAndItsStatesDraw() throws {
        let full = NoopScoreReasons(recovery: 78, gap: nil, stored: (78, drivers), again: nil, vitals: [try vital("hrv", 66)])
        for reasons in [full, .learning(nights: 0, needed: 4), .noScore(nil), .unexplained, nil] {
            XCTAssertNotNil(ImageRenderer(content: NoopWhyCard(reasons: reasons).noopKit(.flare, .energy).frame(width: 374)).uiImage)
        }
    }

    // MARK: Six readings

    func testAReadingIsJudgedOnlyAgainstTheWearersOwnNormal() throws {
        let up = NoopSixReading.night(.hrv, try vital("hrv", 65), recent: [])
        XCTAssertEqual(up.change, "+5")
        XCTAssertEqual(up.up, true)
        XCTAssertEqual(up.verdict, .good)
        XCTAssertEqual(NoopSixReading.night(.resting, try vital("rhr", 66), recent: []).verdict, .plain)
        XCTAssertEqual(NoopSixReading.night(.breathing, try vital("resp", 66, out: true), recent: []).verdict, .watch)
        // On the shown scale it did not move.
        let same = NoopSixReading.night(.hrv, try vital("hrv", 60.2), recent: [])
        XCTAssertEqual(same.change, "\u{00B1}0")
        XCTAssertNil(same.up)
        XCTAssertNil(NoopSixReading.night(.hrv, try vital("hrv", 66, own: false), recent: []).change)
        XCTAssertNil(NoopSixReading.night(.hrv, nil, recent: [1]).figure)
    }

    func testStepsStressAndWeight() {
        XCTAssertEqual(NoopSixReading.steps(4_310, usual: 4_730, recent: []).change, "\u{2212}420")
        XCTAssertNil(NoopSixReading.steps(4_310, usual: nil, recent: []).change)
        XCTAssertNil(NoopSixReading.steps(nil, usual: 4_730, recent: []).figure)
        XCTAssertNil(NoopSixReading.stress(nil, recent: []).figure)
        XCTAssertEqual(NoopSixReading.stress(0.2, recent: []).verdict, .good)
        XCTAssertEqual(NoopSixReading.stress(2.9, recent: []).verdict, .low)
        XCTAssertNil(NoopSixReading.weight([], change: nil, units: .metric).figure)
        XCTAssertEqual(NoopSixReading.weight(Array(repeating: 78, count: 40), change: nil, units: .metric).recent.count, NoopSixReading.days)
    }

    /// Three across at the usual sizes; the largest letters get a row of their own.
    func testTheTilesGiveWayToLargeLetters() {
        XCTAssertEqual(NoopSixCard.across(.large), 3)
        XCTAssertEqual(NoopSixCard.across(.xxLarge), 2)
        XCTAssertEqual(NoopSixCard.across(.accessibility5), 1)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            XCTAssertNotNil(ImageRenderer(content: NoopSixCard(readings: nil).noopKit(.flare, .body).environment(\.dynamicTypeSize, size).frame(width: 374)).uiImage)
        }
    }

    // MARK: The pill

    func testThePillShowsOnlyOnceTheRingsArePast() {
        XCTAssertFalse(NoopScorePill.passed(ringsFoot: 420, top: 50))
        XCTAssertFalse(NoopScorePill.passed(ringsFoot: 50 + NoopScorePill.height, top: 50))
        XCTAssertTrue(NoopScorePill.passed(ringsFoot: 50 + NoopScorePill.height - 1, top: 50))
        XCTAssertFalse(NoopScorePillState().ringsPassed)
        XCTAssertNotNil(ImageRenderer(content: NoopScorePill(values: NoopRingValues()).noopKit(.flare, .neutral).frame(width: 414)).uiImage)
    }

    /// The panel and the pill show the circles the wearer chose, in the theme's colours where it has one.
    func testTheirFiguresFollowTheChosenCircles() {
        let values = NoopRingValues(recovery: 78, sleep: 0.914, sleepMinutes: 432, energy: 64), flare = NoopThemeRecipe.flare
        XCTAssertEqual(values.short(.sleep), "91")
        XCTAssertEqual(values.short(.recovery), "78")
        XCTAssertNil(values.short(.strain))
        XCTAssertNotNil(values.short(.energy))
        XCTAssertEqual(flare.color(.recovery, values), flare.score(.recovery, 78))
        XCTAssertEqual(flare.color(.energy, values), values.tint(.energy))
        XCTAssertNil(flare.color(.stress, values))
    }

    // MARK: The waking card

    private func span(_ stages: [(Int, Int, String)], kind: LogTimeline.Span.Kind = .sleep, start: Int = 0, end: Int = 600) -> LogTimeline.Span {
        LogTimeline.Span(id: "\(start)", kind: kind, title: "", symbol: "", start: start, end: end, began: start - 100,
                         stages: stages.map { LogTimeline.Span.Stage(start: $0.0, end: $0.1, stage: $0.2) })
    }

    func testTheWakingCardCountsWhatWasSlept() throws {
        let night = try XCTUnwrap(NoopWaking(span([(-100, 0, "wake"), (0, 300, "light"), (300, 400, "deep"), (400, 550, "rem"), (550, 600, "wake")])))
        XCTAssertEqual(night.asleep, 550)
        XCTAssertEqual(night.stages, [100, 300, 150, 150])
        XCTAssertEqual(night.began, Date(timeIntervalSince1970: -100))
        // Without stages its row says all there is; a workout is no night.
        XCTAssertNil(NoopWaking(span([])))
        XCTAssertNil(NoopWaking(span([(0, 300, "light")], kind: .workout)))
    }

    func testTheNightIsTheLongestSleepOfTheDay() {
        let nap = span([], start: 5_000, end: 6_000), night = span([], start: 0, end: 4_000), run = span([], kind: .workout, start: 0, end: 90_000)
        XCTAssertEqual(NoopWaking.night([nap, night, run]), night)
        XCTAssertNil(NoopWaking.night([run]))
    }

    func testTheWakingCardsStatesDraw() throws {
        let night = NoopWaking(span([(0, 300, "light"), (300, 400, "deep")]))
        let full = NoopScoreReasons(recovery: 78, gap: nil, stored: (78, drivers), again: nil, vitals: [])
        for card in [NoopWakingCard(night: night, recovery: 78, reasons: full), NoopWakingCard(night: night, reasons: .learning(nights: 1, needed: 4)), NoopWakingCard(night: nil)] {
            XCTAssertNotNil(ImageRenderer(content: card.noopKit(.flare, .night).frame(width: 320)).uiImage)
        }
    }

    // MARK: Muscular load

    func testTheMostLoadedMuscleLeadsAndTheSharesAreOfTheWeek() {
        let load = NoopMuscleLoad([.chest: 50, .triceps: 30, .shoulders: 20, .calves: 0])
        XCTAssertEqual(load.groups.map(\.group), [.chest, .triceps, .shoulders])
        XCTAssertEqual(load.groups.map { load.percent($0.load) }, [50, 30, 20])
        XCTAssertEqual(load.strength(.chest), 1)
        XCTAssertEqual(load.strength(.shoulders), 0.4)
        XCTAssertNil(load.strength(.calves))
        XCTAssertTrue(NoopMuscleLoad([:]).groups.isEmpty)
        for state in [load, NoopMuscleLoad([:]), nil] {
            XCTAssertNotNil(ImageRenderer(content: NoopMuscleLoadCard(load: state, open: {}).noopKit(.flare, .move).frame(width: 374)).uiImage)
        }
    }

    // MARK: Only in this theme

    func testTheCardsAreOnTheirPagesInThisThemeOnly() {
        let key = NoopTheme.key, before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        let cards = [NoopWhyCard.section, NoopSixCard.section, NoopScorePill.section, NoopWakingCard.section, NoopMuscleLoadCard.section]
        XCTAssertEqual(Set(cards.map(\.theme)), ["flare"])
        XCTAssertEqual(NoopRecoveryPage.sections.filter { $0.id == NoopWhyCard.section.id }.count, 1)
        for theme in ["volt", "flare"] {
            UserDefaults.standard.set(theme, forKey: key)
            let on = theme == "flare"
            for card in cards { XCTAssertEqual(NoopThemeCards.shows(card), on, card.id) }
            XCTAssertEqual(NoopPageLayout.standardOrder(page: "recovery", catalog: NoopRecoveryPage.sections).contains(NoopWhyCard.section.id), on)
            XCTAssertEqual(NoopPageLayout.standardOrder(page: "today", catalog: NoopAct2Screens.todaySections).contains(NoopSixCard.section.id), on)
            XCTAssertEqual(NoopPageLayout.standardOrder(page: "fitness", catalog: [NoopMuscleLoadCard.section]).contains(NoopMuscleLoadCard.section.id), on)
        }
    }
}
