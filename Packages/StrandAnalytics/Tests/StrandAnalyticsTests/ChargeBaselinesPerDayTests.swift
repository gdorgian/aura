import XCTest
@testable import StrandAnalytics
import WhoopStore

/// Each scored day's Charge baseline reads only the 90 nights before it, and Charge's spread learns fast
/// while young (2026-11-13).
final class ChargeBaselinesPerDayTests: XCTestCase {

    private static func nights(_ values: [Double], endingOn last: String) -> [(day: String, value: Double?)] {
        values.enumerated().map { i, v in
            (day: ChargeBaselines.dayKey(last, plus: i - (values.count - 1))!, value: v)
        }
    }

    func testAnchorIsTheDayBefore() {
        XCTAssertEqual(ChargeBaselines.anchorDay(forScoredDay: "2026-03-01"), "2026-02-28")
        XCTAssertEqual(ChargeBaselines.anchorDay(forScoredDay: "2024-03-01"), "2024-02-29")
        XCTAssertEqual(ChargeBaselines.anchorDay(forScoredDay: "2026-01-01"), "2025-12-31")
        XCTAssertNil(ChargeBaselines.anchorDay(forScoredDay: "not-a-day"))
    }

    func testDayKeyIsTheInverseOfIsoEpochDay() {
        let start = Baselines.isoEpochDay("2023-12-25")!
        for offset in 0..<1_200 {
            let key = ChargeBaselines.dayKey("2023-12-25", plus: offset)!
            XCTAssertEqual(Baselines.isoEpochDay(key), start + offset, key)
        }
    }

    /// The default window holds the anchor and the 89 days before it.
    func testTheDefaultWindowIsNinetyDays() {
        let anchor = "2026-11-12"
        let own: [(day: String, value: Double?)] = [
            (day: ChargeBaselines.dayKey(anchor, plus: -90)!, value: 40),
            (day: ChargeBaselines.dayKey(anchor, plus: -89)!, value: 50),
            (day: anchor, value: 60),
        ]
        let h = ChargeBaselines.history(imported: [], own: own, anchorDay: anchor,
                                        cfg: ChargeBaselines.hrvCfg, baselineEpoch: 0)
        XCTAssertEqual(h.values, [50, 60])
    }

    /// The defect: a day's baseline moved when later nights arrived. Now later nights never take part.
    func testLaterNightsDoNotMoveAPastDaysBaseline() {
        let scoredDay = "2026-07-15"
        let before = Self.nights((0..<40).map { 55 + Double($0 % 5) }, endingOn: "2026-07-14")
        let later = Self.nights((0..<120).map { _ in 80 }, endingOn: "2026-11-12")
        let anchor = ChargeBaselines.anchorDay(forScoredDay: scoredDay)!
        let cfg = ChargeBaselines.restingHRCfg
        let alone = ChargeBaselines.history(imported: [], own: before, anchorDay: anchor, cfg: cfg, baselineEpoch: 0)
        let withLater = ChargeBaselines.history(imported: [], own: before + later, anchorDay: anchor,
                                                cfg: cfg, baselineEpoch: 0)
        XCTAssertEqual(alone, withLater)
    }

    /// The scored night is never part of its own baseline.
    func testResolveLeavesTheScoredNightOut() {
        func row(_ day: String, rhr: Int) -> DailyMetric {
            DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: rhr, avgHrv: 50, recovery: nil, strain: nil,
                        exerciseCount: nil)
        }
        let own = (1...20).map { row(ChargeBaselines.dayKey("2026-11-13", plus: -$0)!, rhr: 55) }
        let quiet = ChargeBaselines.resolve(imported: [], own: own, scoredDay: "2026-11-13",
                                            hrvEpoch: 0, recoveryEpoch: 0)
        let spiked = ChargeBaselines.resolve(imported: [], own: own + [row("2026-11-13", rhr: 90)],
                                             scoredDay: "2026-11-13", hrvEpoch: 0, recoveryEpoch: 0)
        XCTAssertEqual(quiet, spiked)
        XCTAssertEqual(quiet.restingHR.nValid, 20)
    }

    /// Charge's spread leaves its floor within the young nights; the shared config's barely moves.
    func testChargeSpreadLearnsFastWhileYoung() {
        let values: [Double?] = (0..<10).map { $0 % 2 == 0 ? 54 : 62 }
        let shared = Baselines.foldHistory(values, cfg: Baselines.restingHRCfg)
        let charge = Baselines.foldHistory(values, cfg: ChargeBaselines.restingHRCfg)
        XCTAssertEqual(shared.baseline, charge.baseline, accuracy: 1e-12, "the centre is unchanged")
        XCTAssertGreaterThan(charge.spread, shared.spread)
    }

    /// Configs without the early spread half-life fold exactly as before.
    func testOtherConfigsAreUnchanged() {
        XCTAssertNil(Baselines.hrvCfg.earlyHalfLifeS)
        XCTAssertNil(Baselines.restingHRCfg.earlyHalfLifeS)
        XCTAssertEqual(ChargeBaselines.hrvCfg.earlyHalfLifeS, ChargeBaselines.earlySpreadHalfLife)
    }
}
