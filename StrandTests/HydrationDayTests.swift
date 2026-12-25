import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The water screen's day: drink credits, the usual glass and the usual drinks.
final class HydrationDayTests: XCTestCase {

    private func at(_ hour: Double) -> Date {
        Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)).addingTimeInterval(hour * 3600)
    }

    func testDrinksCreditTheirFactor() {
        let entries = [HydrationEntry(amountMl: 300), HydrationEntry(amountMl: 200, drink: "juice"),
                       HydrationEntry(amountMl: 330, drink: "beer"), HydrationEntry(amountMl: 150, drink: "wine")]
        XCTAssertEqual(HydrationEntries.total(entries), 300 + 180 + 165, accuracy: 1e-9)
    }

    func testOldEntriesReadAsWater() throws {
        let json = #"[{"id":"6E1B7C2A-1C1E-4C5D-9D8B-1A2B3C4D5E6F","amountMl":250,"loggedAt":0}]"#
        let decoded = try JSONDecoder().decode([HydrationEntry].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.first?.kind, .water)
        XCTAssertEqual(decoded.first?.creditedMl, 250)
    }

    func testWaterTagIsStoredAsNil() {
        XCTAssertNil(HydrationEntry(amountMl: 250, drink: "water").drink)
    }

    func testEditKeepsTheDrink() {
        let e = HydrationEntry(amountMl: 240, drink: "coffee")
        XCTAssertEqual(HydrationEntries.updating([e], id: e.id, amountMl: 350).first?.kind, .coffee)
    }

    func testGlassIsTheMedianWater() {
        let entries = [250, 330, 330, 500, 200].map { HydrationEntry(amountMl: $0) } + [HydrationEntry(amountMl: 60, drink: "coffee")]
        XCTAssertEqual(HydrationDay.glass(from: entries), 330)
        XCTAssertEqual(HydrationDay.glass(from: []), 250)
    }

    func testUsualsComeFromTheTimeOfDayAndSkipTheGlass() {
        let entries = [
            HydrationEntry(amountMl: 330, loggedAt: at(9)),
            HydrationEntry(amountMl: 240, loggedAt: at(9), drink: "coffee"),
            HydrationEntry(amountMl: 240, loggedAt: at(10), drink: "coffee"),
            HydrationEntry(amountMl: 500, loggedAt: at(16), drink: "sparkling"),
        ]
        let morning = HydrationDay.usuals(from: entries, hour: 9.5, glassMl: 330)
        XCTAssertEqual(morning.first, .init(drink: .coffee, ml: 240))
        XCTAssertEqual(morning.count, 3)
        XCTAssertFalse(morning.contains(.init(drink: .water, ml: 330)))
    }

    func testUsualsFillWithTheMostLoggedBeforeDefaults() {
        let entries = [
            HydrationEntry(amountMl: 240, loggedAt: at(9), drink: "coffee"),
            HydrationEntry(amountMl: 300, loggedAt: at(20), drink: "tea"),
            HydrationEntry(amountMl: 300, loggedAt: at(21), drink: "tea"),
            HydrationEntry(amountMl: 330, loggedAt: at(19), drink: "juice"),
        ]
        // At 9: coffee by the hour, then tea (logged twice) and juice before any default.
        XCTAssertEqual(HydrationDay.usuals(from: entries, hour: 9, glassMl: 250),
                       [.init(drink: .coffee, ml: 240), .init(drink: .tea, ml: 300), .init(drink: .juice, ml: 330)])
    }

    func testArcPutsTheUsualInTheMiddleAndAlternatesOutward() {
        let entries = [
            HydrationEntry(amountMl: 240, loggedAt: at(9), drink: "coffee"),
            HydrationEntry(amountMl: 500, loggedAt: at(12), drink: "water"),
            HydrationEntry(amountMl: 500, loggedAt: at(13), drink: "water"),
            HydrationEntry(amountMl: 500, loggedAt: at(14), drink: "water"),
            HydrationEntry(amountMl: 300, loggedAt: at(20), drink: "tea"),
            HydrationEntry(amountMl: 300, loggedAt: at(21), drink: "tea"),
        ]
        // Usual (this hour) = coffee, then water (3), tea (2), then the catalogue: sparkling, electrolyte, ...
        let order = HydrationDay.arcOrder(usuals: [.init(drink: .coffee, ml: 240)], entries: entries)
        XCTAssertEqual(order.count, HydrationDrink.allCases.count)
        XCTAssertEqual(Set(order), Set(HydrationDrink.allCases))
        XCTAssertEqual(order[4], .coffee)
        XCTAssertEqual(order[3], .water)
        XCTAssertEqual(order[5], .tea)
        XCTAssertEqual(order[2], .sparkling)
        XCTAssertEqual(order[6], .electrolyte)
    }

    func testUsualsFillWithDefaults() {
        XCTAssertEqual(HydrationDay.usuals(from: [], hour: 12, glassMl: 250).map(\.drink), [.coffee, .sparkling, .tea])
    }

    func testLoggedDrinksBringTheirWater() {
        XCTAssertEqual(LogBook.drinkCredit(item: "tea", amount: 2, unit: nil, note: nil)?.ml, HydrationDrink.tea.usualSize * 2)
        XCTAssertEqual(LogBook.drinkCredit(item: "coffee", amount: 120, unit: "mg", note: nil)?.ml, HydrationDrink.coffee.usualSize)
        XCTAssertEqual(LogBook.drinkCredit(item: "alcohol", amount: 1, unit: nil, note: "Beer")?.drink, .beer)
        XCTAssertEqual(LogBook.drinkCredit(item: "alcohol", amount: 1, unit: nil, note: "Wine")?.drink, .wine)
        XCTAssertNil(LogBook.drinkCredit(item: "alcohol", amount: 1, unit: nil, note: nil))
        XCTAssertNil(LogBook.drinkCredit(item: "water", amount: 250, unit: "ml", note: nil))
        XCTAssertNil(LogBook.drinkCredit(item: "sauna", amount: nil, unit: nil, note: nil))
    }

    // Since 18 Nov 2026: a black coffee logged in Nutrition counted no water and was not a drink.
    private func food(_ name: String, grams: Double? = nil, serving: String? = nil, _ n: [Nutrient: Double]) -> FoodLogRow {
        FoodLogRow(id: name, deviceId: "d", name: name, serving: serving, grams: grams, source: "search",
                   nutrients: Nutrients(n), createdAt: 0)
    }

    @MainActor func testDrinkLoggedAsFoodCountsWater() {
        let coffee = food("black coffee", grams: 240, [.energy: 19, .carbs: 3.7, .protein: 0, .fat: 0])
        XCTAssertEqual(Repository.drinkKind(coffee), .coffee)
        XCTAssertEqual(Repository.foodWater(coffee), 235, accuracy: 2)
        let noSize = food("Black Coffee", serving: "1 cup", [.energy: 2])
        XCTAssertEqual(Repository.foodWater(noSize), 239, accuracy: 2)
        XCTAssertEqual(Repository.foodWater(food("red wine", grams: 150, [.energy: 125])), 0)
        XCTAssertNil(Repository.drinkKind(food("chicken breast", grams: 150, [.protein: 46])))
        XCTAssertEqual(Repository.foodWater(food("chicken breast", grams: 150, [.protein: 46])), 0)
    }
}

/// Water other apps write to Apple Health (a LARQ bottle's app): the names on the water page's Apple Health row,
/// where they are kept, and when the setup hint shows.
@MainActor
final class ImportedWaterTests: XCTestCase {
    private let suiteName = "ImportedWaterTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func repo() async throws -> Repository {
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(try await WhoopStore.inMemory())
        return repo
    }

    private func day(_ offset: Int) -> String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: offset, to: Date())!)
    }

    func testNamesComeMostFirstOncePerAppWithoutEmptyOnes() {
        let names = HydrationStore.sourceNames([
            (name: "Shortcuts", ml: 250), (name: "LARQ", ml: 400), (name: " LARQ ", ml: 300),
            (name: "Mi Fitness", ml: 0), (name: "", ml: 500), (name: "HidrateSpark", ml: 250),
        ])
        XCTAssertEqual(names, ["LARQ", "HidrateSpark", "Shortcuts"])
        XCTAssertEqual(HydrationStore.sourceNames([]), [])
    }

    func testNamesAreReplacedNotStackedAndOnlyAChangeReloads() async throws {
        let repo = try await repo()
        let today = day(0), yesterday = day(-1)
        let start = repo.hydrationSeq
        repo.setImportedHydrationSources([yesterday: ["Shortcuts"], today: ["LARQ"]], defaults: defaults)
        XCTAssertEqual(repo.hydrationImportedSources(day: today, defaults: defaults), ["LARQ"])
        XCTAssertEqual(repo.hydrationSeq, start + 1)

        repo.setImportedHydrationSources([yesterday: ["Shortcuts"], today: ["LARQ"]], defaults: defaults)
        XCTAssertEqual(repo.hydrationSeq, start + 1, "the same names write nothing and reload nothing")

        repo.setImportedHydrationSources([today: ["LARQ", "Shortcuts"]], defaults: defaults)
        XCTAssertEqual(repo.hydrationImportedSources(day: today, defaults: defaults), ["LARQ", "Shortcuts"])
        XCTAssertEqual(repo.hydrationImportedSources(day: yesterday, defaults: defaults), [], "older days go")
        XCTAssertEqual(repo.hydrationSeq, start + 2)

        repo.setImportedHydrationSources([today: []], defaults: defaults)
        XCTAssertNil(defaults.object(forKey: HydrationStore.importedSourcesKey))
        XCTAssertEqual(repo.hydrationImportedSources(day: today, defaults: defaults), [])
    }

    func testImportedWeekCountsTheLastSevenDays() async throws {
        let repo = try await repo()
        var week = await repo.hydrationImportedWeek(endingOn: day(0))
        XCTAssertEqual(week, 0)
        await repo.setImportedHydration([day(-8): 900])
        week = await repo.hydrationImportedWeek(endingOn: day(0))
        XCTAssertEqual(week, 0, "8 days ago is outside the week")
        await repo.setImportedHydration([day(-6): 300, day(0): 200])
        week = await repo.hydrationImportedWeek(endingOn: day(0))
        XCTAssertEqual(week, 500)
    }

    func testHintShowsWithoutWaterOrAccessAndRestsWhenHidden() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func shows(usable: Bool = true, connected: Bool = true, week: Double = 0, hidden: Date? = nil) -> Bool {
            WaterHealthHint.shows(healthUsable: usable, healthConnected: connected, importedWeekMl: week,
                                  dismissedAt: hidden, now: now)
        }
        XCTAssertTrue(shows(), "connected, but no other app wrote water this week")
        XCTAssertTrue(shows(connected: false, week: 0))
        XCTAssertTrue(shows(connected: false, week: 500), "no Health access: imported rows may be old")
        XCTAssertFalse(shows(week: 500), "water arrives: nothing to set up")
        XCTAssertFalse(shows(usable: false), "a build that can never reach Health")
        XCTAssertFalse(shows(hidden: now.addingTimeInterval(-86_400)))
        XCTAssertFalse(shows(hidden: now.addingTimeInterval(-WaterHealthHint.quietFor + 60)))
        XCTAssertTrue(shows(hidden: now.addingTimeInterval(-WaterHealthHint.quietFor)))
    }
}
