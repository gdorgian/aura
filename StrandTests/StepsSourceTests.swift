import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Where daily steps come from.
final class StepsSourceTests: XCTestCase {
    private func day(_ d: String, _ steps: Int?, recovery: Double? = 60) -> DailyMetric {
        DailyMetric(day: d, totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: 55, avgHrv: 60, recovery: recovery, strain: 10, exerciseCount: nil,
                    spo2Pct: nil, skinTempDevC: nil, respRateBpm: nil, steps: steps, activeKcalEst: nil,
                    spo2Red: nil, spo2Ir: nil, skinTempC: nil)
    }

    private var strap: [DailyMetric] { [day("2026-11-10", 9000), day("2026-11-11", nil), day("2026-11-12", 0)] }
    private var phone: [DailyMetric] { [day("2026-11-10", 7000), day("2026-11-11", 6500), day("2026-11-12", 4000)] }

    func testAutomaticTakesTheStrapAndFillsMissedDaysFromThePhone() {
        let out = StepsSource.apply(.automatic, to: strap, phone: phone)
        XCTAssertEqual(out.map(\.steps), [9000, 6500, 4000])
        XCTAssertEqual(out.map(\.recovery), strap.map(\.recovery), "nothing but steps moves")
    }

    func testStrapAloneAndPhoneAlone() {
        XCTAssertEqual(StepsSource.apply(.strap, to: strap, phone: phone).map(\.steps), [9000, nil, 0])
        XCTAssertEqual(StepsSource.apply(.phone, to: strap, phone: phone).map(\.steps), [7000, 6500, 4000])
        XCTAssertEqual(StepsSource.apply(.phone, to: strap, phone: []).map(\.steps), [nil, nil, nil], "no phone, no steps")
    }

    func testALockedDayTakesThePhonesLargerCountOnAutomaticAlone() {
        let days = [day("2026-12-20", 8), day("2026-12-21", 8), day("2026-12-22", 3000)]
        let phone = [day("2026-12-20", 6000), day("2026-12-21", 6000), day("2026-12-22", 2500)]
        let held = ["2026-12-20": 8.0, "2026-12-22": 3000.0]
        XCTAssertEqual(StepsSource.apply(.automatic, to: days, phone: phone, held: held).map(\.steps), [6000, 8, 3000])
        XCTAssertEqual(StepsSource.apply(.strap, to: days, phone: phone, held: held).map(\.steps), [8, 8, 3000])
    }

    func testHoursTheStrapMissedAddThePhonesOnAutomaticAlone() {
        let gaps = ["2026-11-10": 1200, "2026-11-11": 900]
        // 11 Nov has no strap count, so the phone's whole day already holds those hours.
        XCTAssertEqual(StepsSource.apply(.automatic, to: strap, phone: phone, gaps: gaps).map(\.steps), [10_200, 6500, 4000])
        XCTAssertEqual(StepsSource.apply(.strap, to: strap, phone: phone, gaps: gaps).map(\.steps), [9000, nil, 0])
        XCTAssertEqual(StepsSource.apply(.phone, to: strap, phone: phone, gaps: gaps).map(\.steps), [7000, 6500, 4000])
    }

    func testALockedDayTakesThePhonesWholeDayWithoutTheGapsOnTop() {
        let out = StepsSource.apply(.automatic, to: [day("2026-12-20", 8)], phone: [day("2026-12-20", 6000)],
                                    held: ["2026-12-20": 8], gaps: ["2026-12-20": 500])
        XCTAssertEqual(out.map(\.steps), [6000])
    }

    func testMissedHoursAreSummedByLocalDay() {
        let noon = Int(Repository.dayKeyDate("2026-11-10")!.timeIntervalSince1970) + 12 * 3_600
        XCTAssertEqual(Repository.stepGaps([(ts: noon, steps: 10), (ts: noon + 3_600, steps: 5), (ts: noon + 86_400, steps: 7)]),
                       ["2026-11-10": 15, "2026-11-11": 7])
    }

    @MainActor func testTheHistoryAsksForTheChosenSources() {
        let auto = Repository.sourceCandidates(forKey: "steps", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                               stepsSource: .automatic)
        XCTAssertTrue(auto.contains(MetricSourceCandidate(source: "apple-health", key: "steps")))
        let strapOnly = Repository.sourceCandidates(forKey: "steps", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                                    stepsSource: .strap)
        XCTAssertFalse(strapOnly.contains { $0.source == "apple-health" })
        let phoneOnly = Repository.sourceCandidates(forKey: "steps", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                                    stepsSource: .phone)
        XCTAssertEqual(phoneOnly, [MetricSourceCandidate(source: "apple-health", key: "steps")])
        let hrv = Repository.sourceCandidates(forKey: "hrv", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                              stepsSource: .phone)
        XCTAssertNotEqual(hrv, phoneOnly, "only steps follow the choice")
    }

    // MARK: - A strap's computed zero yields to a count (DX23876/noop#61)

    private func p(_ v: Double, _ source: String) -> ResolvedMetricPoint {
        ResolvedMetricPoint(day: "2026-12-05", value: v, source: source, sourceKey: "steps")
    }
    private let computed: Set<String> = ["strap-1-noop", "my-whoop-noop"]

    func testComputedZeroStepsYieldToThePhonesCount() {
        XCTAssertTrue(Repository.takesDay(p(426, "apple-health"), from: p(0, "strap-1-noop"), key: "steps", computedSources: computed))
    }

    func testARealStrapCountKeepsItsDay() {
        XCTAssertFalse(Repository.takesDay(p(426, "apple-health"), from: p(3_100, "strap-1-noop"), key: "steps", computedSources: computed))
        XCTAssertFalse(Repository.takesDay(p(426, "apple-health"), from: p(0, "strap-1"), key: "steps", computedSources: computed))
    }

    func testOnlyStepsAndOnlyACount() {
        XCTAssertFalse(Repository.takesDay(p(55, "apple-health"), from: p(0, "strap-1-noop"), key: "resting_hr", computedSources: computed))
        XCTAssertFalse(Repository.takesDay(p(0, "apple-health"), from: p(0, "strap-1-noop"), key: "steps", computedSources: computed))
        XCTAssertTrue(Repository.takesDay(p(10, "apple-health"), from: nil, key: "resting_hr", computedSources: computed))
    }
}
