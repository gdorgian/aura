import XCTest
import WhoopStore
@testable import StrandAnalytics

final class MealPlannerTests: XCTestCase {
    private struct Person {
        var name: String
        var kcal: Double
        var protein: Double
        var diet = MealDiet()
    }

    /// Ten made-up people: small and large, cut and bulk, and each way of eating.
    private let people = [
        Person(name: "small, cut", kcal: 1350, protein: 83),
        Person(name: "large, bulk", kcal: 3600, protein: 171),
        Person(name: "vegetarian", kcal: 2000, protein: 100, diet: MealDiet(avoids: [.vegetarian])),
        Person(name: "vegan", kcal: 2200, protein: 110, diet: MealDiet(avoids: [.vegan])),
        Person(name: "small, vegan, cut", kcal: 1200, protein: 88, diet: MealDiet(avoids: [.vegan])),
        Person(name: "no dairy", kcal: 2400, protein: 130, diet: MealDiet(avoids: [.dairy])),
        Person(name: "no gluten", kcal: 1900, protein: 100, diet: MealDiet(avoids: [.gluten])),
        Person(name: "high protein", kcal: 2300, protein: 187),
        Person(name: "no nuts, no pork", kcal: 2600, protein: 140, diet: MealDiet(avoids: [.nuts, .pork])),
        Person(name: "vegan, no gluten, no nuts, bulk", kcal: 3000, protein: 130, diet: MealDiet(avoids: [.vegan, .gluten, .nuts])),
    ]

    private func dishes(_ diet: MealDiet = MealDiet()) -> [MealDish] {
        MealRecipes.all.filter { diet.allows($0) }.map { MealDish($0) }
    }

    /// Carbohydrate and fat as the diet plan's balanced split sets them.
    private func need(_ kcal: Double, _ protein: Double, eaten: MealMacros = .zero, slots: [MealSlot] = MealSlot.allCases,
                      day: String = "2026-12-24", recent: Set<String> = []) -> MealPlanner.Need {
        let left = max(0, kcal - protein * 4)
        let fat = (min(left, kcal * 0.3) / 9).rounded()
        return .init(target: MealMacros(kcal: kcal, protein: protein, carbs: ((left - fat * 9) / 4).rounded(), fat: fat),
                     eaten: eaten, slots: slots, day: day, recent: recent)
    }

    func testTenPeopleAreWithinTheirTargets() {
        for person in people {
            for day in ["2026-12-24", "2026-12-25", "2027-01-03"] {
                let need = need(person.kcal, person.protein, day: day)
                let dishes = dishes(person.diet)
                let plan = MealPlanner.plan(need, dishes: dishes)
                let total = MealPlanner.total(need, picks: plan, dishes: dishes)
                XCTAssertEqual(plan.map(\.slot), MealSlot.allCases, "\(person.name) \(day)")
                XCTAssertLessThanOrEqual(abs(total.kcal - person.kcal), person.kcal * 0.05, "\(person.name) \(day)")
                XCTAssertGreaterThanOrEqual(total.protein, person.protein - 0.5, "\(person.name) \(day)")
                XCTAssertTrue(MealPlanner.misses(need, total: total).isEmpty, "\(person.name) \(day)")
                XCTAssertEqual(Set(plan.map(\.dish)).count, plan.count, "\(person.name) eats a dish twice")
                for pick in plan {
                    let recipe = MealRecipes.byId[pick.dish]!
                    XCTAssertTrue(person.diet.allows(recipe), "\(person.name) \(recipe.name)")
                    XCTAssertTrue(recipe.slots.contains(pick.slot))
                    XCTAssertTrue(MealPlanner.servingRange.contains(pick.servings))
                }
            }
        }
    }

    func testSameInputsSamePlanWhateverTheOrder() {
        let dishes = dishes(), need = need(2000, 100)
        let plan = MealPlanner.plan(need, dishes: dishes)
        XCTAssertEqual(plan, MealPlanner.plan(need, dishes: dishes))
        XCTAssertEqual(plan, MealPlanner.plan(need, dishes: dishes.reversed()))
    }

    /// Written down, so a plan that changes by itself between two builds is seen: Swift's own hash would do that.
    func testDaysDiffer() {
        let dishes = dishes()
        let plans = (10..<17).map { MealPlanner.plan(need(2000, 100, day: "2026-12-\($0)"), dishes: dishes).map(\.dish) }
        XCTAssertGreaterThan(Set(plans).count, 3)
    }

    func testLateInTheDayPlansOnlyWhatIsLeft() {
        let dishes = dishes()
        let eaten = MealMacros(kcal: 1100, protein: 40, carbs: 140, fat: 40)
        let need = need(2000, 100, eaten: eaten, slots: [.dinner, .snack])
        let plan = MealPlanner.plan(need, dishes: dishes)
        XCTAssertEqual(plan.map(\.slot), [.dinner, .snack])
        let total = MealPlanner.total(need, picks: plan, dishes: dishes)
        XCTAssertEqual(total.kcal, 2000, accuracy: 100)
        XCTAssertGreaterThanOrEqual(total.protein, 99.5)
    }

    func testOneMealLeft() {
        let dishes = dishes()
        let need = need(2000, 100, eaten: MealMacros(kcal: 1500, protein: 60, carbs: 190, fat: 55), slots: [.dinner])
        let plan = MealPlanner.plan(need, dishes: dishes)
        XCTAssertEqual(plan.map(\.slot), [.dinner])
        XCTAssertTrue(MealPlanner.misses(need, total: MealPlanner.total(need, picks: plan, dishes: dishes)).isEmpty)
    }

    /// Too little left for every meal: the snack goes first and dinner stays. Nothing left: no plan.
    func testLittleOrNothingLeft() {
        XCTAssertEqual(MealPlanner.fitting(MealSlot.allCases, kcal: 650), [.breakfast, .lunch, .dinner])
        XCTAssertEqual(MealPlanner.fitting([.lunch, .dinner, .snack], kcal: 250), [.dinner])
        XCTAssertEqual(MealPlanner.fitting([.dinner, .snack], kcal: 60), [])
        let over = need(2000, 100, eaten: MealMacros(kcal: 2100, protein: 90, carbs: 200, fat: 80), slots: [.dinner, .snack])
        XCTAssertEqual(MealPlanner.plan(over, dishes: dishes()), [])
    }

    /// A target out of reach still gets the closest plan, and says what is missing. No single plate makes it up.
    func testSaysWhatCannotBeMet() throws {
        let dishes = dishes()
        let late = need(2600, 140, eaten: MealMacros(kcal: 300, protein: 10, carbs: 40, fat: 10), slots: [.dinner, .snack])
        let plan = MealPlanner.plan(late, dishes: dishes)
        XCTAssertEqual(plan.count, 2)
        for pick in plan {
            XCTAssertLessThanOrEqual(MealPlanner.total(need(1, 0), picks: [pick], dishes: dishes).kcal, 2600 * 0.4)
        }
        let miss = MealPlanner.misses(late, total: MealPlanner.total(late, picks: plan, dishes: dishes))
        XCTAssertLessThan(try XCTUnwrap(miss.kcal), -130)

        // Keto: 30 g of carbohydrate is under what these recipes hold, and the plan says so.
        var keto = need(2000, 110)
        keto.target.carbs = 30
        keto.target.fat = 160
        keto.carbLimit = 30
        let low = MealPlanner.total(keto, picks: MealPlanner.plan(keto, dishes: dishes), dishes: dishes)
        XCTAssertLessThan(low.carbs, 75)
        XCTAssertNotNil(MealPlanner.misses(keto, total: low).carbs)
    }

    func testNoRecipeFits() {
        XCTAssertEqual(MealPlanner.plan(need(2000, 100), dishes: []), [])
        let onlyLunch = dishes().filter { $0.id == "tuna-beans" }
        XCTAssertEqual(MealPlanner.plan(need(2000, 100), dishes: onlyLunch).map(\.slot), [.lunch])
    }

    func testAKeptMealStaysAndTheRestFitsAroundIt() {
        let dishes = dishes(), need = need(2000, 100)
        let kept = MealPick(slot: .lunch, dish: "beef-chili", servings: 1.5)
        let plan = MealPlanner.plan(need, dishes: dishes, kept: [kept])
        XCTAssertEqual(plan.map(\.slot), [.breakfast, .dinner, .snack])
        XCTAssertFalse(plan.contains { $0.dish == "beef-chili" })
        XCTAssertTrue(MealPlanner.misses(need, total: MealPlanner.total(need, picks: plan + [kept], dishes: dishes)).isEmpty)
    }

    func testSwapGivesAnotherDishAndNotOnePassed() throws {
        let dishes = dishes(), need = need(2000, 100)
        let plan = MealPlanner.plan(need, dishes: dishes)
        let lunch = try XCTUnwrap(plan.first { $0.slot == .lunch })
        let others = plan.filter { $0.slot != .lunch }
        let next = MealPlanner.alternatives(for: .lunch, need: need, others: others, dishes: dishes, without: [lunch.dish])
        let first = try XCTUnwrap(next.first)
        XCTAssertEqual(first.slot, .lunch)
        XCTAssertFalse(next.contains { $0.dish == lunch.dish })
        XCTAssertTrue(Set(next.map(\.dish)).isDisjoint(with: others.map(\.dish)))
        XCTAssertEqual(Set(next.map(\.dish)).count, next.count)
        XCTAssertTrue(MealPlanner.misses(need, total: MealPlanner.total(need, picks: others + [first], dishes: dishes)).isEmpty)
        let passed = MealPlanner.plan(need, dishes: dishes, passed: [.lunch: [lunch.dish]])
        XCTAssertNotEqual(passed.first { $0.slot == .lunch }?.dish, lunch.dish)
    }

    func testMealsStillToCome() {
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 8 * 60, done: [], logged: [:]), MealSlot.allCases)
        // A coffee is not breakfast; a real breakfast is.
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 9 * 60, done: [], logged: [.breakfast: 20]), MealSlot.allCases)
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 9 * 60, done: [], logged: [.breakfast: 400]), [.lunch, .dinner, .snack])
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 13 * 60, done: [.lunch], logged: [:]), [.dinner, .snack])
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 19 * 60, done: [], logged: [:]), [.dinner, .snack])
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 22 * 60 + 10, done: [], logged: [:]), [.snack])
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 24 * 60 + 30, done: [], logged: [:]), [])
        XCTAssertEqual(MealPlanner.slot(atMinute: 24 * 60 + 30), .snack)
    }

    /// 16:8 from 12:00 to 20:00 leaves breakfast out, an early window dinner, and nothing is planned once it closed.
    func testNoMealIsPlannedInAFast() {
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 8 * 60, done: [], logged: [:], window: 720..<1200), [.lunch, .dinner, .snack])
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 8 * 60, done: [], logged: [:], window: 480..<960), [.breakfast, .lunch, .snack])
        XCTAssertEqual(MealPlanner.slotsLeft(minute: 1210, done: [], logged: [:], window: 720..<1200), [])
    }

    func testLeftovers() {
        XCTAssertNil(MealPlanner.leftover(makes: 1, servings: 0.5))
        XCTAssertEqual(MealPlanner.leftover(makes: 4, servings: 1.25), 1.25)
        XCTAssertEqual(MealPlanner.leftover(makes: 4, servings: 2.5), 1.5)
        XCTAssertEqual(MealPlanner.leftover(makes: 2, servings: 1.25), 0.75)
        XCTAssertNil(MealPlanner.leftover(makes: 2, servings: 1.5))
    }
}
