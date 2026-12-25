import XCTest
@testable import StrandAnalytics

final class ImportedDrinksTests: XCTestCase {
    private typealias I = ImportedDrinks
    private func drink(_ id: String, _ at: Int, _ ml: Double, app: String = "Bottle", kind: String? = nil) -> I.Drink {
        I.Drink(id: id, at: at, ml: ml, app: app, kind: kind)
    }

    func testThreeDrinksStayThree() {
        let three = [drink("c", 9_000, 330), drink("a", 1_000, 250), drink("b", 5_000, 200, kind: "coffee")]
        let read = I.counted(three, own: [], links: [:])
        XCTAssertEqual(read.drinks.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(read.drinks[1].kind, "coffee")
        XCTAssertEqual(read.drinks.reduce(0) { $0 + $1.ml }, 780, "the day's sum is the drinks added up")
    }

    func testADrinkWrittenBackCountsOnce() {
        let own = [I.Own(key: "noop:water:1", at: 1_000, ml: 250)]
        let read = I.counted([drink("copy", 1_030, 250), drink("real", 4_000, 250)], own: own, links: [:])
        XCTAssertEqual(read.drinks.map(\.id), ["real"])
        XCTAssertEqual(read.links, ["copy": "noop:water:1"])
    }

    func testARoundedCopyIsStillTheCopy() {
        // 250 ml written back as 8.5 US fluid ounces.
        let read = I.counted([drink("copy", 1_000, 251.4)], own: [.init(key: "k", at: 1_000, ml: 250)], links: [:])
        XCTAssertTrue(read.drinks.isEmpty)
    }

    func testAnEditInAuraNeverMakesTheCopyCount() {
        let edited = [I.Own(key: "k", at: 1_600, ml: 400)]
        let read = I.counted([drink("copy", 1_000, 250)], own: edited, links: ["copy": "k"])
        XCTAssertTrue(read.drinks.isEmpty)
        // Aura's sample is off Health for a moment while it is written again: the link waits for it.
        let gap = I.counted([drink("copy", 1_000, 250)], own: [], links: ["copy": "k"])
        XCTAssertEqual(gap.links, ["copy": "k"])
        XCTAssertTrue(I.counted([drink("copy", 1_000, 250)], own: edited, links: gap.links).drinks.isEmpty)
    }

    func testARemovedAuraDrinkLeavesTheOtherAppsOwn() {
        XCTAssertEqual(I.counted([drink("copy", 1_000, 250)], own: [], links: ["copy": "k"]).drinks.map(\.id), ["copy"])
    }

    func testOneAuraDrinkHidesOneDrinkOfAnApp() {
        // Two glasses in the same minute in the other app, one in Aura: one is the copy, one is real.
        let two = [drink("a", 1_000, 250), drink("b", 1_020, 250)]
        let read = I.counted(two, own: [.init(key: "k", at: 1_000, ml: 250)], links: [:])
        XCTAssertEqual(read.drinks.map(\.id), ["b"])
        XCTAssertEqual(I.counted(two, own: [.init(key: "k", at: 1_000, ml: 250)], links: read.links).drinks.map(\.id), ["b"], "the next read says the same")
    }

    func testAnotherAmountOrAnotherTimeIsAnotherDrink() {
        let own = [I.Own(key: "k", at: 1_000, ml: 250)]
        XCTAssertEqual(I.counted([drink("a", 1_000, 330), drink("b", 1_100, 250)], own: own, links: [:]).drinks.count, 2)
    }

    func testTwoAppsWithTheSameDrinkCountItOnce() {
        let read = I.counted([drink("a", 1_000, 500), drink("b", 1_005, 500, app: "Diary"), drink("c", 1_010, 500)], own: [], links: [:])
        XCTAssertEqual(read.drinks.map(\.id), ["a", "c"], "the bottle's own second drink stays")
    }

    func testEmptySamplesAndOldLinksGo() {
        let read = I.counted([drink("zero", 1, 0), drink("bad", 2, .nan)], own: [], links: ["gone": "k"])
        XCTAssertTrue(read.drinks.isEmpty)
        XCTAssertTrue(read.links.isEmpty)
    }

    func testKinds() {
        XCTAssertEqual(I.kind(named: "Iced Coffee"), "coffee")
        XCTAssertEqual(I.kind(named: "Green tea"), "tea")
        XCTAssertEqual(I.kind(named: "Bier"), "beer")
        for nothing in [nil, "", "Water", "Steak", "Winegum"] { XCTAssertNil(I.kind(named: nothing), nothing ?? "nil") }
    }
}
