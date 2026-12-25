import XCTest
import WhoopStore
@testable import NOOP_Staging

final class FoodRankerTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// 2026-11-02 is a Monday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func entry(_ name: String, _ day: Int, _ hour: Int, _ minute: Int = 0) -> FoodRanker.Logged {
        .init(name: name, ts: Int(at(day, hour, minute).timeIntervalSince1970), day: String(format: "2026-11-%02d", day))
    }

    func testTimeOfDayLeads() {
        let log = (2...6).flatMap { [entry("Greek yogurt", $0, 8), entry("Pasta", $0, 20)] }
        XCTAssertEqual(FoodRanker.rank(log, now: at(9, 8, 15), calendar: cal).first?.key, "greek yogurt")
        XCTAssertEqual(FoodRanker.rank(log, now: at(9, 19, 45), calendar: cal).first?.key, "pasta")
        XCTAssertTrue(FoodRanker.rank(log, now: at(9, 8, 15), calendar: cal).first!.timely)
    }

    func testRecentHabitsBeatOldOnes() {
        let old = (1...6).map { entry("Muesli", $0, 8) }
        let new = (20...23).map { entry("Oats", $0, 8) }
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 8))!
        XCTAssertEqual(FoodRanker.rank(old + new, now: now, calendar: cal).first?.key, "oats")
    }

    func testPairingsMoveUpAfterTheFirstFood() {
        let log = (2...4).flatMap { [entry("Eggs", $0, 8), entry("Toast", $0, 8, 5)] } + (5...8).map { entry("Banana", $0, 8) }
        XCTAssertEqual(FoodRanker.rank(log, now: at(9, 8), calendar: cal).first?.key, "banana", "the most recent habit alone")
        let ranked = FoodRanker.rank(log, now: at(9, 8), context: ["eggs"], calendar: cal)
        XCTAssertFalse(ranked.contains { $0.key == "eggs" }, "already in the meal")
        XCTAssertEqual(ranked.first?.key, "toast", "eggs are in: toast comes with them")
    }

    func testHiddenNeverAndPassedSink() {
        let log = (2...6).flatMap { [entry("Coffee", $0, 8), entry("Tea", $0, 8)] }
        XCTAssertFalse(FoodRanker.rank(log, now: at(9, 8), hidden: ["coffee"], calendar: cal).contains { $0.key == "coffee" })
        XCTAssertEqual(FoodRanker.rank(log, now: at(9, 8), passes: ["coffee": 6], calendar: cal).first?.key, "tea")
    }

    func testTheUsualBreakfastIsTheLargestSetEatenOnThreeDays() {
        var log: [FoodRanker.Logged] = []
        for d in 2...5 { log += [entry("Yogurt", d, 8), entry("Banana", d, 8), entry("Coffee", d, 8, 5)] }
        log += [entry("Croissant", 6, 8), entry("Coffee", 6, 8)]
        log += (2...6).map { entry("Pasta", $0, 20) }
        let t = FoodRanker.template(log, meal: "Breakfast", now: at(9, 8), calendar: cal)
        XCTAssertEqual(t?.keys, ["banana", "coffee", "yogurt"])
        XCTAssertEqual(t?.days, 4)
        XCTAssertNil(FoodRanker.template(log, meal: "Dinner", now: at(9, 20), calendar: cal), "one food is not a meal")
    }

    func testNoTemplateFromTwoDays() {
        let log = (2...3).flatMap { [entry("Yogurt", $0, 8), entry("Banana", $0, 8)] }
        XCTAssertNil(FoodRanker.template(log, meal: "Breakfast", now: at(9, 8), calendar: cal))
    }

    func testFastOnAYearOfLogs() {
        let foods = (0..<80).map { "Food \($0)" }
        var log: [FoodRanker.Logged] = []
        for d in 0..<365 { for m in 0..<6 { log.append(.init(name: foods[(d * 7 + m * 13) % 80], ts: 1_760_000_000 + d * 86_400 + m * 10_000, day: "d\(d)")) } }
        let start = Date()
        _ = FoodRanker.rank(log, now: Date(timeIntervalSince1970: 1_760_000_000 + 365 * 86_400), context: ["food 3"])
        _ = FoodRanker.template(log, meal: "Breakfast", now: Date(timeIntervalSince1970: 1_760_000_000 + 365 * 86_400))
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.25)
    }
}

final class FoodUsualPhraseTests: XCTestCase {
    func testUsualPhrases() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 8))!
        XCTAssertEqual(FoodRoutine.usualMeal(in: "the usual", now: morning, calendar: cal), "Breakfast")
        XCTAssertEqual(FoodRoutine.usualMeal(in: "Usual lunch", now: morning, calendar: cal), "Lunch")
        XCTAssertEqual(FoodRoutine.usualMeal(in: "my usual dinner", now: morning, calendar: cal), "Dinner")
        XCTAssertEqual(FoodRoutine.usualMeal(in: "I had my usual breakfast", now: morning, calendar: cal), "Breakfast")
        XCTAssertNil(FoodRoutine.usualMeal(in: "usual coffee place", now: morning, calendar: cal))
        XCTAssertNil(FoodRoutine.usualMeal(in: "2 eggs", now: morning, calendar: cal))
    }
}
