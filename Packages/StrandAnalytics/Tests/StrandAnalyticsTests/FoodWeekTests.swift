import XCTest
import WhoopStore
@testable import StrandAnalytics

final class FoodWeekTests: XCTestCase {
    private func plants(_ name: String, _ language: String = "en") -> [String] { PlantVariety.plants(in: name, language: language) }

    func testAPlantIsOnePlantHoweverItIsWritten() {
        for name in ["Tomato", "Cherry tomatoes", "Tomatoes, raw", "Plum tomato"] { XCTAssertEqual(plants(name), ["tomato"], name) }
        XCTAssertEqual(plants("Apples, raw, with skin"), ["apple"])
        XCTAssertEqual(plants("Nuts, almonds"), ["almond"])
        XCTAssertEqual(plants("Greek salad with cucumber, olives and onion"), ["cucumber", "olive", "onion"])
        XCTAssertEqual(plants("Raspberries"), ["raspberry"])
    }

    /// The longer name wins: a sweet potato is not a potato, brown rice is a whole grain, green beans are a vegetable.
    func testLongerNamesWin() {
        XCTAssertEqual(plants("Sweet potatoes, baked"), ["sweetpotato"])
        XCTAssertEqual(plants("Green beans"), ["greenbean"])
        XCTAssertEqual(plants("Brown rice"), ["brownrice"])
        XCTAssertEqual(plants("Pumpkin seeds"), ["pumpkinseed"])
        XCTAssertEqual(plants("Black pepper"), ["blackpepper"])
    }

    func testWhatIsMadeFromAPlantIsNotThePlant() {
        for name in ["Apple juice", "Orange juice", "Potato chips", "Olive oil", "Oil, olive", "Strawberry jam", "Carrot cake",
                     "Banana bread", "Almond milk", "Lemon flavoured water", "Corn flakes", "Corn syrup", "Coconut oil",
                     "White rice", "Bread", "Pasta", "Coffee", "Jelly beans", "Coffee beans", "Tomato ketchup", "Hot dog",
                     "Moussaka", "Pearl", "Appletiser", ""] {
            XCTAssertEqual(plants(name), [], name)
        }
        XCTAssertEqual(plants("Rye bread"), ["rye"])
        XCTAssertEqual(plants("Peanut butter"), ["peanut"])
    }

    /// "Juice" speaks for every plant named with it; oil only for its own.
    func testAWordForSeveralPlantsSpeaksForAllOfThem() {
        for name in ["Orange and mango juice", "Lemon ginger tea", "Apple & blackcurrant drink", "Strawberry banana yogurt"] {
            XCTAssertEqual(plants(name), [], name)
        }
        XCTAssertEqual(plants("Zumo de naranja y mango", "es"), [])
        XCTAssertEqual(plants("Bebida de avena", "es"), [])
        XCTAssertEqual(plants("Tomate con aceite de oliva", "es"), ["tomato"])
        XCTAssertEqual(plants("Peanut butter and strawberry jam"), ["peanut"])
        XCTAssertEqual(plants("Tomato, cucumber and olive oil"), ["tomato", "cucumber"])
        XCTAssertEqual(plants("Lentils, carrot, apple juice"), ["lentil", "carrot"])
    }

    func testTheAppsOwnLanguageIsReadFirst() {
        XCTAssertEqual(plants("Rote Bete", "de"), ["beetroot"])
        XCTAssertEqual(plants("Paprika", "de"), ["bellpepper"])
        XCTAssertEqual(plants("Paprika", "en"), ["paprika"])
        XCTAssertEqual(plants("Judías verdes", "es"), ["greenbean"])
        XCTAssertEqual(plants("Zumo de naranja", "es"), [])
        XCTAssertEqual(plants("Свёкла", "ru"), ["beetroot"])
        XCTAssertEqual(plants("ტკბილი კარტოფილი", "ka"), ["sweetpotato"])
        XCTAssertEqual(plants("Apples, raw", "ka"), ["apple"])
    }

    func testEveryPlantIsFoundByItsOwnNameInEveryLanguage() {
        for plant in Plant.all {
            for language in Plant.languages {
                XCTAssertNotNil(plant.words[language], "\(plant.id) \(language)")
                XCTAssertEqual(plants(plant.name(language), language), [plant.id], "\(plant.id) \(language)")
            }
        }
    }

    func testProcessingSaysOnlyWhatIsKnown() {
        func p(_ n: String, nova: Int? = nil, packaged: Bool = false) -> FoodProcessing { .of(name: n, nova: nova, packaged: packaged) }
        XCTAssertEqual(p("Bread", nova: 4, packaged: true), .ultra)
        XCTAssertEqual(p("Bread", nova: 3, packaged: true), .other)
        XCTAssertEqual(p("Bread", nova: 7), .unknown)
        XCTAssertEqual(p("Instant noodles"), .ultra)
        XCTAssertEqual(p("Cola", packaged: true), .ultra)
        for plain in ["Apples, raw, with skin", "Boiled egg", "Chicken breast, grilled", "Rice, white, cooked", "Milk, whole", "Black coffee"] {
            XCTAssertEqual(p(plain), .other, plain)
        }
        for unsure in ["Bread", "Cheese", "Yogurt", "Moussaka", "Chicken burger", "Peanut butter", "Rice milk", "Apple pie", "Lunch", "Hummus", "Popcorn", "Tofu", "Rye bread", ""] {
            XCTAssertEqual(p(unsure), .unknown, unsure)
        }
        XCTAssertEqual(p("Tomatoes", packaged: true), .unknown)
    }

    func testAWeekCountsEachPlantOnceAndSplitsItsEnergy() {
        let dish = FoodMakeup(parts: [.init(name: "Tomato", share: 0.1), .init(name: "Lentils", share: 0.6), .init(name: "Sausage", share: 0.3, nova: 4, packaged: true)])
        let week = FoodWeek([
            .init(name: "Tomato", kcal: 20, packaged: false, makeup: nil),
            .init(name: "Cherry tomatoes", kcal: 20, packaged: false, makeup: nil),
            .init(name: "Lentil stew", kcal: 500, packaged: false, makeup: dish),
            .init(name: "Dinner out", kcal: 460, packaged: false, makeup: nil),
        ])
        XCTAssertEqual(Set(week.plants.keys), ["tomato", "lentil"])
        XCTAssertEqual(week.plants["tomato"], ["Tomato", "Cherry tomatoes"])
        XCTAssertEqual(week.ultra, 150, accuracy: 0.01)
        XCTAssertEqual(week.other, 390, accuracy: 0.01)
        XCTAssertEqual(week.unknown, 460, accuracy: 0.01)
        XCTAssertTrue(week.canSay)
        let thirds = FoodMakeup(parts: ["Apple", "Pear", "Plum"].map { .init(name: $0, share: 1.0 / 3) })
        XCTAssertEqual(FoodWeek([.init(name: "Bowl", kcal: 300, packaged: false, makeup: thirds)]).unknown, 0)
        XCTAssertFalse(FoodWeek([.init(name: "Dinner out", kcal: 460, packaged: false, makeup: nil)]).canSay)
        XCTAssertFalse(FoodWeek([]).canSay)
    }

    func testACorrectionReplacesWhatTheNameSays() {
        let eaten = [FoodWeek.Eaten(name: "Orange chicken", kcal: 400, packaged: false, makeup: nil),
                     .init(name: "Ratatouille", kcal: 200, packaged: false, makeup: nil)]
        let week = FoodWeek(eaten, corrections: [FoodWeek.key("orange  Chicken"): [], FoodWeek.key("Ratatouille"): ["aubergine", "tomato", "gone"]])
        XCTAssertEqual(Set(week.plants.keys), ["aubergine", "tomato"])
        XCTAssertEqual(week.foods["Orange chicken"], [])
    }
}
