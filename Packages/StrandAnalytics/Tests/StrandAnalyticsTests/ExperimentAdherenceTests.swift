import XCTest
@testable import StrandAnalytics

/// A05.1 (accuracy audit, 19 Dec 2026): an experiment checks the plan was followed on both sides before it
/// says anything about the thing tested.
final class ExperimentAdherenceTests: XCTestCase {

    private let sleep = ExperimentOutcome(key: "totalSleepMin", title: "Time asleep", unit: "min", better: .higher)
    private func day(_ i: Int) -> String { CorrelationEngine.shiftDay("2026-11-01", by: i)! }

    /// 14 alternating nights, a 28-night baseline cycling through 414, 417 and 420 min.
    private func report(logged: Set<String>, onMin: Double, offMin: Double) -> ExperimentReport {
        let plan = ExperimentPlan(id: "read-1", title: "Reading", itemID: "reading", outcome: sleep, layout: .alternating,
                                  washout: 0, minimumPerSide: 5, plannedNights: 14, startDay: day(0))
        var outcomes: [String: Double] = [:]
        for i in 1...28 { outcomes[day(-i)] = [414, 417, 420][i % 3] }
        for i in 0..<14 { outcomes[day(i)] = i % 2 == 0 ? onMin : offMin }
        return ExperimentEngine.report(plan: plan, outcomes: outcomes, logged: logged, lastNight: day(13))
    }

    private var onNights: Set<String> { Set((0..<14).filter { $0 % 2 == 0 }.map(day)) }
    private var offNights: Set<String> { Set((0..<14).filter { $0 % 2 == 1 }.map(day)) }

    /// Done on every off night and on none of the on nights: the reverse of the plan. No claim about reading.
    func testAReversedScheduleMakesNoClaim() {
        let r = report(logged: offNights, onMin: 420, offMin: 480)
        XCTAssertNil(r.range)
        XCTAssertEqual("\(r.status)", "notFollowed")
        XCTAssertEqual(r.off.skipped, 7, "an off night it was done on goes against the plan")
    }

    /// Done every night: the off side did the thing too, so nothing was compared.
    func testDoneOnEveryNightMakesNoClaim() {
        let r = report(logged: onNights.union(offNights), onMin: 420, offMin: 480)
        XCTAssertNil(r.range)
        if case .verdict = r.status { XCTFail("no verdict when the off nights were not off: \(r.status)") }
    }

    /// Followed as planned, the verdict keeps its sign.
    func testAFollowedScheduleKeepsItsSign() {
        let r = report(logged: onNights, onMin: 480, offMin: 420)
        guard case .verdict(let v) = r.status else { return XCTFail("\(r.status)") }
        XCTAssertTrue(v.movedSomething)
        XCTAssertEqual(r.difference ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(r.better, true)
        XCTAssertEqual(r.off.skipped, 0)
    }
}
