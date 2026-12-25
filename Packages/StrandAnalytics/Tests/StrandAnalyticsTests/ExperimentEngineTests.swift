import XCTest
@testable import StrandAnalytics

final class ExperimentEngineTests: XCTestCase {

    private let deep = ExperimentOutcome(key: "deepMin", title: "Deep sleep", unit: "min", better: .higher)

    private func day(_ i: Int) -> String { CorrelationEngine.shiftDay("2026-11-01", by: i)! }

    private func plan(_ layout: ExperimentLayout, washout: Int = 0, nights: Int = 28, minimum: Int = 7,
                      id: String = "mag-1") -> ExperimentPlan {
        ExperimentPlan(id: id, title: "Magnesium", itemID: "magnesium", outcome: deep, layout: layout, washout: washout,
                       minimumPerSide: minimum, plannedNights: nights, startDay: day(0))
    }

    /// 28 nights before the start, each ~80 min deep sleep with a little jitter (spread ~2–3 min).
    private func baseline() -> [String: Double] {
        var out: [String: Double] = [:]
        for i in 1...28 { out[day(-i)] = 80 + Double((i * 7) % 5) - 2 }
        return out
    }

    // MARK: Schedule

    func testLayouts() {
        let alt = (0..<4).map { ExperimentSchedule.night(at: $0, layout: .alternating, washout: 0) }
        XCTAssertEqual(alt, [.on, .off, .on, .off])
        let blocks = (0..<8).map { ExperimentSchedule.night(at: $0, layout: .blocks(nights: 3), washout: 1) }
        XCTAssertEqual(blocks, [.on, .on, .on, .washout(.off), .off, .off, .washout(.on), .on], "no washout in the first block")
        let ba = (0..<5).map { ExperimentSchedule.night(at: $0, layout: .beforeAfter(baseline: 2), washout: 1) }
        XCTAssertEqual(ba, [.off, .off, .washout(.on), .on, .on])
    }

    func testOutsideThePlan() {
        let p = plan(.alternating, nights: 4)
        XCTAssertEqual(ExperimentSchedule.night(on: day(-1), plan: p), .outside)
        XCTAssertEqual(ExperimentSchedule.night(on: day(4), plan: p), .outside)
        XCTAssertEqual(ExperimentSchedule.night(on: day(3), plan: p, stoppedAfter: day(1)), .outside)
    }

    func testPlansThatCannotAnswerAreRefused() {
        XCTAssertThrowsError(try ExperimentSchedule.validate(plan(.blocks(nights: 2), washout: 2)))
        XCTAssertThrowsError(try ExperimentSchedule.validate(plan(.alternating, nights: 10, minimum: 7)))
        XCTAssertNoThrow(try ExperimentSchedule.validate(plan(.blocks(nights: 7), washout: 1)))
    }

    // MARK: Noise

    func testNoiseNeedsEnoughBaseline() {
        let thin = Dictionary(uniqueKeysWithValues: (1...5).map { (day(-$0), 80.0) })
        let n = ExperimentNoise.measure(values: thin, before: day(0))
        XCTAssertFalse(n.isReady)
        XCTAssertEqual(n.nights, 5)
        XCTAssertTrue(ExperimentNoise.measure(values: baseline(), before: day(0)).isReady)
    }

    func testNoiseIgnoresSlowDriftAndOneWildNight() {
        // A steady climb of 1 min a night has back-to-back jumps of exactly 1: tiny noise despite a 27 min drift.
        var drift: [String: Double] = [:]
        for i in 1...28 { drift[day(-i)] = 100 - Double(i) + (i % 2 == 0 ? 0.5 : -0.5) }
        drift[day(-10)] = 10   // one terrible night
        let spread = ExperimentNoise.measure(values: drift, before: day(0)).spread ?? .infinity
        XCTAssertLessThan(spread, 3)
    }

    // MARK: Verdicts

    func testTheVerdictRule() {
        XCTAssertEqual(ExperimentEngine.verdict(difference: 1, range: -2...3, noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .noChange)
        XCTAssertEqual(ExperimentEngine.verdict(difference: 3, range: -2...9, noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .notCalled)
        XCTAssertEqual(ExperimentEngine.verdict(difference: 6, range: 1...11, noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .early)
        XCTAssertEqual(ExperimentEngine.verdict(difference: 8, range: 5...11, noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .clear)
        XCTAssertEqual(ExperimentEngine.verdict(difference: 12, range: 9...15, noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .strong)
        XCTAssertEqual(ExperimentEngine.verdict(difference: 12, range: 9...15, noise: 4, onNights: 10, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .clear, "strong needs twice the nights")
        XCTAssertEqual(ExperimentEngine.verdict(difference: 12, range: 9...15, noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: true), .early, "a stopped experiment says at most early")
        XCTAssertEqual(ExperimentEngine.verdict(difference: -12, range: -15...(-9), noise: 4, onNights: 14, offNights: 14,
                                                minimumPerSide: 7, stoppedEarly: false), .strong, "both directions")
    }

    // MARK: Reports

    /// 28 nights of 7-night blocks; on nights get +`effect` min of deep sleep.
    private func run(effect: Double, logEvery: Bool = true) -> ExperimentReport {
        let p = plan(.blocks(nights: 7))
        var outcomes = baseline()
        var logged = Set<String>()
        for i in 0..<28 {
            let isOn = ExperimentSchedule.night(at: i, layout: p.layout, washout: 0) == .on
            outcomes[day(i)] = 80 + Double((i * 3) % 5) - 2 + (isOn ? effect : 0)
            if isOn, logEvery || i % 2 == 0 { logged.insert(day(i)) }
        }
        return ExperimentEngine.report(plan: p, outcomes: outcomes, logged: logged, lastNight: day(27))
    }

    func testABigEffectIsStrong() {
        let r = run(effect: 15)
        XCTAssertEqual(r.status, .verdict(.strong))
        XCTAssertEqual(r.difference ?? 0, 15, accuracy: 1.5)
        XCTAssertEqual(r.better, true)
        XCTAssertEqual(r.nightsDone, 28)
    }

    func testNoEffectIsNoChangeOrNotCalled() {
        let r = run(effect: 0)
        guard case .verdict(let v) = r.status else { return XCTFail("\(r.status)") }
        XCTAssertFalse(v.movedSomething, "\(v)")
    }

    func testSkippedOnNightsAreLeftOut() {
        let r = run(effect: 15, logEvery: false)
        XCTAssertGreaterThan(r.on.skipped, 0)
        XCTAssertEqual(r.on.counted + r.on.skipped, 14)
    }

    func testNothingIsJudgedBeforeTheEnd() {
        let p = plan(.blocks(nights: 7))
        let r = ExperimentEngine.report(plan: p, outcomes: baseline(), logged: [], lastNight: day(10))
        XCTAssertEqual(r.status, .running)
        XCTAssertEqual(r.nightsDone, 11)
    }

    func testNoBaselineSaysSo() {
        let r = ExperimentEngine.report(plan: plan(.alternating, nights: 14), outcomes: [:], logged: [], lastNight: day(20))
        XCTAssertEqual(r.status, .noBaseline(nights: 0, pairs: 0))
    }

    func testTheSameNightsAlwaysGiveTheSameRange() {
        XCTAssertEqual(run(effect: 6).range, run(effect: 6).range)
    }
}
