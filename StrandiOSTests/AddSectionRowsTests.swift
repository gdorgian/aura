import XCTest
@testable import NOOP_Staging

/// The Add sheet's rows, and what a pick there does to the page.
@MainActor
final class AddSectionRowsTests: XCTestCase {
    private var catalogs: [(page: String, catalog: [NoopPageSection])] {
        NoopDefaults.pageCatalogs + [(page: "nutrition", catalog: NoopNutritionScreen.sections)]
    }

    private func layout(_ page: String) -> NoopPageLayout {
        NoopPageLayout(page: "test-rows", catalog: catalogs.first { $0.page == page }!.catalog)
    }

    override func setUp() { clear() }
    override func tearDown() { clear() }

    private func clear() {
        for key in [NoopPageLayout.orderKey("test-rows"), "noop.layout.test-rows.known", "noop.layout.test-rows.version"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func testRowsHoldEverySectionOnceAndNoneAlone() {
        for (page, catalog) in catalogs {
            let rows = NoopSectionRow.rows(catalog)
            XCTAssertEqual(rows.flatMap(\.sections).map(\.id).sorted(), catalog.map(\.id).sorted(), page)
            XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, page)
            // A row of cards from another page is named after it, so it stands with one card too.
            XCTAssertTrue(rows.allSatisfy { $0.sections.count > 1 || NoopSectionTopic.pages.contains($0.topic) }, page)
            if rows.contains(where: { $0.topic == .headers }) { XCTAssertEqual(rows.first?.topic, .headers, page) }
        }
    }

    func testTodaysHeadersAreTheOnesItsQuestionsGoUnder() {
        let headers = layout("today").catalog.filter { $0.topic == .headers }.map(\.id)
        XCTAssertEqual(Set(headers), Set(NoopAgesPlanTodayCard.heroes + ["heart-big"]))
    }

    func testTilesAreHalfWide() {
        for (page, catalog) in catalogs {
            XCTAssertTrue(catalog.filter { $0.topic == .tiles }.allSatisfy(\.half), page)
        }
    }

    func testLooksOfOneThingShareARow() {
        for (page, catalog) in catalogs {
            for (look, group) in Dictionary(grouping: catalog.filter { $0.look != nil }, by: \.look) {
                XCTAssertGreaterThan(group.count, 1, "\(page) \(look ?? "")")
                XCTAssertEqual(Set(group.map(\.topic)).count, 1, "\(page) \(look ?? "")")
            }
        }
    }

    private func section(_ id: String, _ topic: NoopSectionTopic) -> NoopPageSection {
        NoopPageSection(id: id, title: id, detail: "", topic: topic)
    }

    func testSinglesShareMoreAndALastOneJoinsTheRowAbove() {
        let two = NoopSectionRow.rows([section("a", .headers), section("b", .heart), section("c", .tools)])
        XCTAssertEqual(two.map(\.topic), [.headers, .more])
        XCTAssertEqual(two[1].sections.map(\.id), ["b", "c"])
        let one = NoopSectionRow.rows([section("a", .heart), section("b", .heart), section("c", .tools)])
        XCTAssertEqual(one.map(\.topic), [.heart])
        XCTAssertEqual(one[0].sections.map(\.id), ["a", "b", "c"])
    }

    func testAHeaderReplacesOnlyTheFirstHeader() {
        let today = layout("today")
        XCTAssertEqual(today.adding("rings", to: ["breathe", "sleep", "heart-big"]), ["rings", "sleep", "heart-big"])
        XCTAssertEqual(today.adding("rings", to: ["sleep", "day"]), ["rings", "sleep", "day"])
        XCTAssertEqual(layout("rest").adding("hero-ring", to: ["night", "seven"]), ["hero-ring", "night", "seven"])
        XCTAssertEqual(layout("nutrition").adding("hero-tide", to: ["rings", "meals"]), ["hero-tide", "rings", "meals"])
    }

    func testALookIsSwappedInItsPlace() {
        let today = layout("today")
        let draft = ["breathe", "water-glass", "day"]
        XCTAssertEqual(today.adding("water-tide", to: draft, swapping: "water-glass"), ["breathe", "water-tide", "day"])
        XCTAssertEqual(today.adding("water-tide", to: draft), draft + ["water-tide"], "added beside the other look")
        XCTAssertEqual(today.adding("stacks", to: draft, swapping: "water-glass"), draft + ["stacks"], "not a look of water")
        XCTAssertEqual(today.adding("rings", to: ["breathe", "day", "heart-big"], swapping: "heart-big"), ["breathe", "day", "rings"])
        XCTAssertTrue(today.hasOtherLooks("breathe"))
        XCTAssertFalse(today.hasOtherLooks("day"))
        XCTAssertFalse(today.hasOtherLooks("noop.space.m.1"))
    }

    func testAPickOnThePageIsNotAddedTwiceAndATileGoesBeside() {
        let today = layout("today")
        XCTAssertEqual(today.adding("day", to: ["breathe", "day"]), ["breathe", "day"])
        XCTAssertEqual(today.adding("tile-heart", to: ["tile-sleep", "day"], beside: "tile-sleep"), ["tile-sleep", "tile-heart", "day"])
    }

    func testAnUnknownIdInTheDraftSurvivesAPick() {
        XCTAssertEqual(layout("today").adding("rings", to: ["later-build", "breathe", "noop.space.m.1"]),
                       ["later-build", "rings", "noop.space.m.1"])
    }
}
