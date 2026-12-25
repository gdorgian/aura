import XCTest
@testable import StrandAnalytics

/// A few questions, one per habit, the surest answers first.
final class InsightQuestionsTests: XCTestCase {
    private func finding(_ input: String, _ outcome: String = "HRV", level: InsightLevel = .clear) -> PersonalInsight {
        PersonalInsight(input: input, outcome: outcome, unit: "ms", delta: -4, low: -6, high: -2, meanWithout: 50,
                        nWith: 12, nWithout: 20, cohensD: -0.5, adjustedP: 0.01, level: level,
                        higherIsBetter: true, tags: [])
    }

    private func slope(_ input: String) -> HabitSlope {
        HabitSlope(input: input, outcome: "Charge", unit: "%", kind: .dose, step: 1, stepUnit: "drinks",
                   change: -3, low: -5, high: -1, days: 20, size: 0.4, adjustedP: 0.02, higherIsBetter: true, tags: [])
    }

    func testEmptyReportAsksNothing() {
        XCTAssertEqual(InsightQuestions.pick(.empty), [])
    }

    func testOneFinding() {
        let report = InsightReport(findings: [finding("Late caffeine")], progress: [])
        XCTAssertEqual(InsightQuestions.pick(report), [.finding(finding("Late caffeine"))])
    }

    func testClearThenSlopesThenEarlyOnePerHabit() {
        let report = InsightReport(
            findings: [finding("Late caffeine"), finding("Late caffeine", "Charge"), finding("Late bedtime", level: .early),
                       finding("Hard training day")],
            progress: [],
            slopes: [slope("Alcohol"), slope("Late caffeine")])
        XCTAssertEqual(InsightQuestions.pick(report).map(\.input), ["Late caffeine", "Hard training day", "Alcohol", "Late bedtime"])
        // The habit's first, strongest finding stands for it.
        XCTAssertEqual(InsightQuestions.pick(report).first, .finding(finding("Late caffeine")))
    }

    func testAtMostFour() {
        let report = InsightReport(findings: (1...6).map { finding("Habit \($0)") }, progress: [])
        XCTAssertEqual(InsightQuestions.pick(report).map(\.input), ["Habit 1", "Habit 2", "Habit 3", "Habit 4"])
    }
}
