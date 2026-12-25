import XCTest
import WhoopStore
@testable import NOOP_Staging

final class FoodAITests: XCTestCase {

    func testAReplyWithProseAndAFenceStillReads() {
        let reply = """
        Here you go:
        ```json
        {"items":[{"name":"Scrambled eggs","serving":"2 eggs","grams":120,"kcal":180,"protein":13,"carbs":2,"fat":13,"sodium_mg":340},
                  {"name":"Toast","serving":"1 slice","grams":30,"kcal":80,"protein":3,"carbs":14,"fat":1,"fiber":2}]}
        ```
        """
        let items = FoodAI.parse(reply)
        XCTAssertEqual(items.map(\.name), ["Scrambled eggs", "Toast"])
        XCTAssertEqual(items[0].nutrients[.sodium], 340)
        XCTAssertEqual(items[0].grams, 120)
        XCTAssertEqual(items[1].nutrients[.fiber], 2)
        XCTAssertNil(items[1].nutrients[.sodium], "missing stays unknown")
    }

    func testEnergyThatDisagreesWithItsMacrosFollowsTheMacros() {
        let items = FoodAI.parse(#"{"items":[{"name":"Latte","serving":"1 cup","kcal":600,"protein":8,"carbs":12,"fat":7}]}"#)
        XCTAssertEqual(items.first?.kcal, 143, "8×4 + 12×4 + 7×9 = 143, not the 600 guessed")
    }

    func testNothingUsableGivesNothing() {
        XCTAssertTrue(FoodAI.parse("I can't see any food in this picture.").isEmpty)
        XCTAssertTrue(FoodAI.parse(#"{"items":[]}"#).isEmpty)
        XCTAssertTrue(FoodAI.parse(#"{"items":[{"name":"","kcal":100},{"name":"Air","kcal":0}]}"#).isEmpty)
    }

    func testNumbersAsStringsAndAMissingServing() {
        let items = FoodAI.parse(#"{"items":[{"name":"Banana","kcal":"105","carbs":"27"}]}"#)
        XCTAssertEqual(items.first?.kcal, 105)
        XCTAssertEqual(items.first?.serving, "1 portion")
    }

    func testACutOffReplyKeepsTheFoodsItFinished() {
        let reply = #"{"items":[{"name":"Banana","serving":"2","grams":236,"kcal":210,"protein":2.6,"carbs":54,"fat":0.8},{"name":"Walnuts","serving":"4","grams":16,"kcal":105,"protein":2.4,"carbs":2.2,"fat":10.4},{"name":"Oats","serving":"40 g","gra"#
        XCTAssertEqual(FoodAI.parse(reply).map(\.name), ["Banana", "Walnuts"])
    }

    func testNumbersWithUnitsRead() {
        let items = FoodAI.parse(#"{"items":[{"name":"Honey","kcal":"~64 kcal","carbs":"17 g"}]}"#)
        XCTAssertEqual(items.first?.kcal, 64)
    }

    func testADishComesWithItsIngredientsAndIsTheirSum() async {
        let reply = #"{"items":[{"name":"Beetroot khachapuri","serving":"1 piece","grams":250,"kcal":700,"protein":25,"carbs":80,"fat":30,"ingredients":[{"name":"bread dough","grams":120},{"name":"beetroot","grams":60},{"name":"mozzarella cheese","grams":70}]}]}"#
        var items = FoodAI.parse(reply)
        XCTAssertEqual(items.first?.parts.map(\.name), ["bread dough", "beetroot", "mozzarella cheese"])
        items = items.map { var i = $0; i.source = "svea"; return i }
        let grounded = await FoodAI.grounded(items, foods: .shared)
        let dish = try! XCTUnwrap(grounded.first)
        XCTAssertEqual(dish.parts.count, 3)
        XCTAssertEqual(dish.grams ?? 0, 250, accuracy: 0.5)
        let sum = dish.parts.reduce(0) { $0 + $1.kcal }
        XCTAssertEqual(dish.kcal, sum, accuracy: 1)
        XCTAssertTrue(dish.parts.allSatisfy { $0.kcal > 0 }, "\(dish.parts.map { ($0.name, $0.kcal) })")
    }

    func testFoodNamesFollowTheAppLanguage() {
        XCTAssertTrue(FoodAI.namingRule(for: Locale(identifier: "en_GR")).contains("plainly in English,"))
        XCTAssertTrue(FoodAI.namingRule(for: Locale(identifier: "ka_GE")).contains("plainly in Georgian,"))
        XCTAssertFalse(FoodAI.prompt.contains("the language the person used"))
        XCTAssertTrue(FoodAI.prompt.hasSuffix(FoodAI.namingRule(for: AppLanguage.activeLocale)))
        XCTAssertFalse(FoodAI.namingRule(for: Locale(identifier: "en_GR")).contains("\"en\""))
        XCTAssertTrue(FoodAI.namingRule(for: Locale(identifier: "ka_GE")).contains("\"en\""))
    }

    func testEnglishNameAndStringGramsAreRead() {
        let items = FoodAI.parse(#"{"items":[{"name":"კვერცხი","en":"egg","serving":"1","grams":50,"kcal":72,"#
            + #""ingredients":[{"name":"ცომი","en":"wheat dough","grams":"120 g"}]}]}"#)
        XCTAssertEqual(items.first?.matchName, "egg")
        XCTAssertEqual(items.first?.parts.first?.matchName, "wheat dough")
        XCTAssertEqual(items.first?.parts.first?.grams, 120)
    }
}
