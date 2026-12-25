import XCTest
@testable import NOOP_Staging

/// Pins `NoopPageLayout.place`, which puts "Your plan" on Today when the first plan starts.
@MainActor
final class PageLayoutPlaceTests: XCTestCase {
    private let page = "test-place"
    private let catalog = [NoopPageSection(id: "a", title: "A", detail: "", topic: .more),
                           NoopPageSection(id: "b", title: "B", detail: "", topic: .more),
                           NoopPageSection(id: "plan", title: "Plan", detail: "", topic: .more, onByDefault: false)]

    override func setUp() { clear() }
    override func tearDown() { clear() }

    private func clear() {
        for key in [NoopPageLayout.orderKey(page), "noop.layout.\(page).known", "noop.layout.\(page).version"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func testAFreshPageGetsItAfterTheNamedSection() {
        NoopPageLayout.place("plan", page: page, catalog: catalog, after: ["a"])
        XCTAssertEqual(NoopPageLayout(page: page, catalog: catalog).order, ["a", "plan", "b"])
    }

    func testAnArrangedPageKeepsItsOrderAndOffersNothingNew() {
        NoopPageLayout(page: page, catalog: catalog).save(["b", "a"])
        NoopPageLayout.place("plan", page: page, catalog: catalog, after: ["a"])
        let layout = NoopPageLayout(page: page, catalog: catalog)
        XCTAssertEqual(layout.order, ["b", "a", "plan"])
        XCTAssertTrue(layout.suggestions.isEmpty)
    }

    func testWithoutTheNamedSectionItGoesFirst() {
        NoopPageLayout(page: page, catalog: catalog).save(["b"])
        NoopPageLayout.place("plan", page: page, catalog: catalog, after: ["a"])
        XCTAssertEqual(NoopPageLayout(page: page, catalog: catalog).order, ["plan", "b"])
    }

    func testItGoesUnderWhicheverHeroThePageWears() {
        NoopPageLayout(page: page, catalog: catalog).save(["b", "a"])
        NoopPageLayout.place("plan", page: page, catalog: catalog, after: ["a", "b"])
        XCTAssertEqual(NoopPageLayout(page: page, catalog: catalog).order, ["b", "plan", "a"])
    }

    func testAnOpenPageTakesItAtOnce() {
        let open = NoopPageLayout(page: page, catalog: catalog)
        open.listen()
        NoopPageLayout.place("plan", page: page, catalog: catalog, after: ["b"])
        XCTAssertEqual(open.order, ["a", "b", "plan"])
    }

    /// Nutrition's Sober section became a page of its own (22 Dec 2026): a layout saved with it closes up over the place.
    func testASavedSectionThatIsGoneLeavesNoGap() {
        NoopPageLayout(page: page, catalog: catalog).save(["b", "intake-detox", "a"])
        XCTAssertEqual(NoopPageLayout(page: page, catalog: catalog).order, ["b", "a"])
    }
}
