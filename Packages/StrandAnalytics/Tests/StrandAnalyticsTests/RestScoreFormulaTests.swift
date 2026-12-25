import XCTest
@testable import StrandAnalytics
import WhoopStore

/// The sleep score's weights and maps, each pinned to a hand count.
final class RestScoreFormulaTests: XCTestCase {

    private typealias Rest = AnalyticsEngine.Rest

    func testWeights() {
        XCTAssertEqual(Rest.wDuration, 0.50)
        XCTAssertEqual(Rest.wEfficiency, 0.20)
        XCTAssertEqual(Rest.wRestorative, 0.10)
        XCTAssertEqual(Rest.wConsistency, 0.20)
        XCTAssertEqual(Rest.wDuration + Rest.wEfficiency + Rest.wRestorative + Rest.wConsistency, 1, accuracy: 1e-12)
    }

    /// 7 h against an 8 h need (43.75), efficiency 0.90 read as it is (18), deep+REM 180 of 420 min
    /// against the 0.50 target with enough deep (8.57), regularity 0.70 (14).
    func testCompositeHandCount() {
        let score = Rest.composite(tstSeconds: 420 * 60, inBedSeconds: 420 * 60 / 0.9, efficiency: 0.9,
                                   restorativeSeconds: 180 * 60, needHours: 8, consistency: 0.7,
                                   deepSeconds: 80 * 60)
        XCTAssertEqual(score, 84.32, accuracy: 0.005)
        // The same night with trusted in-bed times: efficiency 0.90 maps to 2/3 of the term (13.33).
        let trusted = Rest.composite(tstSeconds: 420 * 60, inBedSeconds: 420 * 60 / 0.9, efficiency: 0.9,
                                     restorativeSeconds: 180 * 60, needHours: 8, consistency: 0.7,
                                     deepSeconds: 80 * 60, inBedTrusted: true)
        XCTAssertEqual(trusted, 79.65, accuracy: 0.005)
    }

    // MARK: Efficiency

    func testEfficiencyMapWhenTrusted() {
        XCTAssertEqual(Rest.efficiencyZero, 0.80)
        XCTAssertEqual(Rest.efficiencyFull, 0.95)
        XCTAssertEqual(Rest.efficiencyScore(0.80, inBedTrusted: true), 0, accuracy: 1e-9)
        XCTAssertEqual(Rest.efficiencyScore(0.875, inBedTrusted: true), 0.5, accuracy: 1e-9)
        XCTAssertEqual(Rest.efficiencyScore(0.95, inBedTrusted: true), 1, accuracy: 1e-9)
        XCTAssertEqual(Rest.efficiencyScore(0.60, inBedTrusted: true), 0, "below 0.80 clamps to nothing")
        XCTAssertEqual(Rest.efficiencyScore(0.99, inBedTrusted: true), 1, "above 0.95 clamps to full")
        XCTAssertEqual(Rest.efficiencyScore(1.2, inBedTrusted: true), 1)
    }

    /// An untrusted night reads its efficiency as it is, the term as it was before the map, so it never
    /// costs more than it did.
    func testEfficiencyAsItIsWhenNotTrusted() {
        for e in [0.0, 0.5, 0.80, 0.875, 0.95, 1.0] {
            XCTAssertEqual(Rest.efficiencyScore(e, inBedTrusted: false), e, accuracy: 1e-9)
        }
        XCTAssertEqual(Rest.efficiencyScore(1.3, inBedTrusted: false), 1)
        XCTAssertEqual(Rest.efficiencyScore(-0.1, inBedTrusted: false), 0)
    }

    /// The four synthetic nights the Python port of the score was run on (scratch `port_new.py`,
    /// `parts_new`, with the minutes in bed after the final wake): the Swift formula must give the same numbers.
    func testMatchesThePythonPortOnFixedNights() throws {
        let nights: [(tst: Double, eff: Double, deep: Double, rem: Double, need: Double, reg: Double?,
                      afterFinalWake: Double?, port: Double)] = [
            (455, 0.93, 70, 105, 8.2, 0.86, 20, 91.13),
            (300, 0.82, 40, 50, 8.0, 0.62, 0, 52.32),
            (510, 0.97, 95, 120, 8.5, 0.91, nil, 96.03),   // not trusted: efficiency as it is
            (390, 0.78, 30, 85, 9.1, nil, 45, 58.03),
        ]
        for n in nights {
            let term = try n.afterFinalWake.map {
                try XCTUnwrap(Rest.efficiencyToFinalWake(asleepMinutes: n.tst, efficiency: n.eff, minutesAfterFinalWake: $0))
            }
            let score = Rest.composite(tstSeconds: n.tst * 60, inBedSeconds: n.tst * 60 / n.eff, efficiency: term ?? n.eff,
                                       restorativeSeconds: (n.deep + n.rem) * 60, needHours: n.need,
                                       consistency: n.reg, deepSeconds: n.deep * 60, inBedTrusted: term != nil)
            XCTAssertEqual(score, n.port, accuracy: 0.011, "\(n)")
        }
    }

    // MARK: Efficiency to the final wake

    func testMinutesAfterFinalWakeRunFromTheLastAsleepStageToTheBlockEnd() {
        let stages = [StageSegment(start: 0, end: 600, stage: "wake"),          // falling asleep
                      StageSegment(start: 600, end: 3_600, stage: "light"),
                      StageSegment(start: 3_600, end: 3_900, stage: "wake"),    // awake in the night
                      StageSegment(start: 3_900, end: 7_200, stage: "deep"),
                      StageSegment(start: 7_200, end: 9_000, stage: "wake")]    // lying in after the final wake
        XCTAssertEqual(Rest.minutesAfterFinalWake(blockEnd: 9_000, stages: stages), 30)
        XCTAssertNil(Rest.minutesAfterFinalWake(blockEnd: 9_000, stages: [StageSegment(start: 0, end: 9_000, stage: "wake")]))
    }

    /// 7 h asleep and 2 h in bed after the final wake (9 h in bed, 78 %): the morning costs nothing.
    func testALongMorningInBedKeepsFullEfficiency() throws {
        let e = try XCTUnwrap(Rest.efficiencyToFinalWake(asleepMinutes: 420, efficiency: 420.0 / 540,
                                                         minutesAfterFinalWake: 120))
        XCTAssertEqual(e, 1, accuracy: 1e-9)
        XCTAssertEqual(Rest.efficiencyScore(e, inBedTrusted: true), 1, accuracy: 1e-9)
    }

    /// 7 h asleep with 60 min awake inside the night and none after the final wake: 0.875, half the term.
    func testAwakeInsideTheNightLosesPoints() throws {
        let e = try XCTUnwrap(Rest.efficiencyToFinalWake(asleepMinutes: 420, efficiency: 420.0 / 480,
                                                         minutesAfterFinalWake: 0))
        XCTAssertEqual(e, 0.875, accuracy: 1e-9)
        XCTAssertEqual(20 * Rest.efficiencyScore(e, inBedTrusted: true), 10, accuracy: 1e-9)
    }

    /// 30 min to fall asleep counts: 420 of 450 min to the final wake.
    func testFallingAsleepCounts() throws {
        let e = try XCTUnwrap(Rest.efficiencyToFinalWake(asleepMinutes: 420, efficiency: 420.0 / 480,
                                                         minutesAfterFinalWake: 30))
        XCTAssertEqual(e, 420.0 / 450, accuracy: 1e-9)
        XCTAssertLessThan(Rest.efficiencyScore(e, inBedTrusted: true), 1)
        XCTAssertNil(Rest.efficiencyToFinalWake(asleepMinutes: 0, efficiency: 0.9, minutesAfterFinalWake: 0))
        XCTAssertNil(Rest.efficiencyToFinalWake(asleepMinutes: 420, efficiency: 0.5, minutesAfterFinalWake: 900))
    }

    // MARK: The confidence gate

    func testInBedTrustRule() {
        // The wearer's edit is trusted whatever staged the night.
        XCTAssertTrue(Rest.inBedTrusted(userEdited: true, hrOnly: true, strapSleepState: false))
        // The strap's own sleep state on a motion-staged night is trusted.
        XCTAssertTrue(Rest.inBedTrusted(userEdited: false, hrOnly: false, strapSleepState: true))
        // Sparse motion without the strap's sleep state, or heart rate alone: not trusted.
        XCTAssertFalse(Rest.inBedTrusted(userEdited: false, hrOnly: false, strapSleepState: false))
        XCTAssertFalse(Rest.inBedTrusted(userEdited: false, hrOnly: true, strapSleepState: true))
    }

    /// The shown score maps efficiency only for nights the pass marked trusted; any other night, an
    /// imported one included, reads it as it is.
    func testShownScoreMapsOnlyTrustedNights() throws {
        let d = DailyMetric(day: "2026-12-01", totalSleepMin: 420, efficiency: 0.875, deepMin: 80,
                            remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                            recovery: nil, strain: nil, exerciseCount: nil)
        let before = Rest.personal
        defer { Rest.personal = before }
        Rest.personal = .init(needHours: 8, consistency: 0.7)
        let asItIs = try XCTUnwrap(Rest.shownComposite(daily: d))
        Rest.personal = .init(needHours: 8, consistency: 0.7,
                              inBedTrustedNightByDay: [d.day: .init(efficiency: 0.875, efficiencyToFinalWake: 0.875)])
        let mapped = try XCTUnwrap(Rest.shownComposite(daily: d))
        // 0.875 read as it is gives 17.5 points; mapped it gives 10.
        XCTAssertEqual(asItIs - mapped, 7.5, accuracy: 0.02)
        // The same row whose low efficiency was a morning in bed: to the final wake it is 0.96, full marks.
        Rest.personal = .init(needHours: 8, consistency: 0.7,
                              inBedTrustedNightByDay: [d.day: .init(efficiency: 0.875, efficiencyToFinalWake: 0.96)])
        XCTAssertEqual(try XCTUnwrap(Rest.shownComposite(daily: d)) - asItIs, 2.5, accuracy: 0.02)
        // Another device's night on the same day (an import winning the merge) carries another efficiency:
        // it is not the trusted night, so it reads as it is.
        let imported = DailyMetric(day: d.day, totalSleepMin: 420, efficiency: 0.86, deepMin: 80,
                                   remMin: 100, lightMin: 240, disturbances: nil, restingHr: nil, avgHrv: nil,
                                   recovery: nil, strain: nil, exerciseCount: nil)
        XCTAssertEqual(try XCTUnwrap(Rest.shownComposite(daily: imported)),
                       try XCTUnwrap(Rest.composite(daily: imported, needHours: 8, consistency: 0.7)), accuracy: 1e-9)
        Rest.personal = nil
        XCTAssertEqual(try XCTUnwrap(Rest.shownComposite(daily: d)),
                       try XCTUnwrap(Rest.composite(daily: d)), "no pass yet: nothing is trusted")
    }
}
