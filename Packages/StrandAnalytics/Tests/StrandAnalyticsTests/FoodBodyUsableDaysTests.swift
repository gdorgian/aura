import XCTest
@testable import StrandAnalytics

/// A12 (accuracy audit, 19 Dec 2026): the Food card says nothing moves the nights only once a finding was
/// possible, and a past day is judged against the calorie goal of that day.
final class FoodBodyUsableDaysTests: XCTestCase {

    private func key(_ i: Int) -> String { CorrelationEngine.shiftDay("2026-09-01", by: i)! }

    /// `n` logged days with the next night measured; every other day a late dinner.
    private func report(days n: Int) -> FoodBodyReport {
        var days: [FoodDayFacts] = [], hrv: [String: Double] = [:]
        for i in 0..<n {
            let bed = 1_788_000_000 + i * 86_400
            days.append(FoodDayFacts(day: key(i), kcal: 2_200, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                                     lastMealTs: bed - (i % 2 == 0 ? 3_600 : 5 * 3_600), bedTs: bed, entries: 4))
            hrv[key(i + 1)] = 60 + Double((i * 7) % 5)
        }
        return FoodBodyEngine.report(days: days, outcomes: [.hrv: hrv], kcalGoal: 2_200, weightKg: 75)
    }

    /// A12.1: 14 paired days, seven late dinners and seven early ones. No finding is possible yet.
    func testFourteenDaysShowTheCountsNotNothing() throws {
        let r = report(days: 14)
        XCTAssertFalse(r.isLearning)
        XCTAssertTrue(r.findings.isEmpty)
        XCTAssertFalse(r.canSayNothing, "seven a side cannot rule anything out")
        let late = try XCTUnwrap(r.usable.first { $0.habit == .lateMeal })
        XCTAssertEqual(late.with, 7)
        XCTAssertEqual(late.without, 7)
    }

    /// A12.2: 2,400 kcal on a day whose goal was 2,000 stays over goal after the goal moves to 2,500.
    func testAPastDayKeepsItsOwnGoal() {
        func day(goal: Double?) -> FoodDayFacts {
            FoodDayFacts(day: key(0), kcal: 2_400, protein: 100, fiber: 20, alcohol: 0, lateCaffeineMg: 0,
                         lastMealTs: nil, bedTs: nil, entries: 3, kcalGoal: goal)
        }
        XCTAssertEqual(FoodHabit.overGoal.answer(day(goal: 2_000), kcalGoal: 2_500, weightKg: 75), true)
        XCTAssertNil(FoodHabit.overGoal.answer(day(goal: nil), kcalGoal: 2_500, weightKg: 75), "no goal known for the day")
    }
}
