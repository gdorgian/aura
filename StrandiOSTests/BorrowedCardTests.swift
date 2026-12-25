import StrandTraining
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// Cards of other pages on Today: their ids, what the wearer's saved order does with them, and when they step aside.
@MainActor
final class BorrowedCardTests: XCTestCase {
    private let catalog = NoopAct2Screens.todaySections
    private var key: String { NoopPageLayout.orderKey("test-borrowed") }
    private var borrowed: [String] { NoopBorrowedCard.allCases.map(\.rawValue) }

    override func setUp() { clear() }
    override func tearDown() { clear() }

    private func clear() {
        for end in ["", ".known", ".version"] { UserDefaults.standard.removeObject(forKey: key + end) }
    }

    private func arrange(_ order: [String], known: [String]) {
        UserDefaults.standard.set(order.joined(separator: ","), forKey: key)
        UserDefaults.standard.set(known.joined(separator: ","), forKey: key + ".known")
        UserDefaults.standard.set(NoopPageLayout.version, forKey: key + ".version")
    }

    private func layout(_ catalog: [NoopPageSection]? = nil) -> NoopPageLayout {
        NoopPageLayout(page: "test-borrowed", catalog: catalog ?? self.catalog)
    }

    func testIdsNameTheirPageAndAreAloneOnToday() {
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count)
        for card in NoopBorrowedCard.allCases {
            let parts = card.rawValue.split(separator: ".").map(String.init)
            XCTAssertEqual(parts.count, 3, card.rawValue)
            XCTAssertEqual("\(card.page)", "from" + parts[1].capitalized, card.rawValue)
            XCTAssertFalse(card.rawValue.contains(","), card.rawValue)
            XCTAssertTrue(NoopSectionTopic.pages.contains(card.section.topic))
        }
        // The home page still has each section (Fitness keeps goals and freshness inside other sections).
        let homes: [NoopSectionTopic: [NoopPageSection]] = [
            .fromNutrition: NoopNutritionScreen.sections, .fromSleep: NoopAct1Screens.restSections,
            .fromRecovery: NoopRecoveryPage.sections, .fromStrain: NoopStrainPage.sections]
        for card in NoopBorrowedCard.allCases {
            if let home = homes[card.page] { XCTAssertTrue(home.contains { $0.id == card.home }, card.rawValue) }
        }
    }

    /// Saved orders hold these: one may be added, never renamed.
    func testIdsStayAsTheyWereSaved() {
        XCTAssertTrue(Set(borrowed).isSuperset(of: [
            "from.fitness.routines", "from.fitness.week", "from.fitness.effortWeek", "from.fitness.freshness", "from.fitness.goals",
            "from.nutrition.meal-plan", "from.nutrition.intake-food", "from.nutrition.intake-quick", "from.nutrition.intake-score",
            "from.nutrition.intake-protein", "from.nutrition.intake-window", "from.nutrition.intake-caffeine",
            "from.nutrition.intake-weight", "from.nutrition.checkin", "from.sleep.seven", "from.sleep.sleep-needed",
            "from.sleep.fall-asleep", "from.trends.markers-tiles", "from.trends.then-now", "from.recovery.tiles", "from.strain.tiles",
        ]))
    }

    func testNothingComesByItself() {
        XCTAssertTrue(Set(NoopPageLayout.standardOrder(page: "today", catalog: catalog)).isDisjoint(with: borrowed))
        XCTAssertTrue(Set(layout().order).isDisjoint(with: borrowed), "a fresh Today")
        arrange(["breathe", "day"], known: ["breathe", "day"])
        let arranged = layout()
        XCTAssertEqual(arranged.order, ["breathe", "day"])
        XCTAssertTrue(Set(arranged.suggestions).isDisjoint(with: borrowed), "nor offered on an arranged one")
    }

    func testASavedOrderKeepsThem() {
        let order = ["breathe", "from.strain.tiles", "day", "from.recovery.tiles"]
        arrange(["breathe", "day"], known: ["breathe", "day"])
        layout().save(order)
        XCTAssertEqual(layout().order, order)
    }

    func testABuildWithoutTheCardKeepsItsPlace() {
        arrange(["breathe", "from.strain.tiles", "day"], known: ["breathe", "day"])
        let older = layout(catalog.filter { NoopBorrowedCard(rawValue: $0.id) == nil })
        XCTAssertEqual(older.order, ["breathe", "day"])
        older.save(["breathe", "day", "sleep"])
        XCTAssertEqual(layout().order, ["breathe", "from.strain.tiles", "day", "sleep"])
    }

    func testABackupCarriesThem() throws {
        let from = try XCTUnwrap(UserDefaults(suiteName: "borrowed-from")), to = try XCTUnwrap(UserDefaults(suiteName: "borrowed-to"))
        defer { from.removePersistentDomain(forName: "borrowed-from"); to.removePersistentDomain(forName: "borrowed-to") }
        let order = "breathe,from.recovery.tiles,day"
        from.set(order, forKey: NoopPageLayout.orderKey("today"))
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.string(forKey: NoopPageLayout.orderKey("today")), order)
    }

    func testFoodTurnedOffTakesItsCardsAway() {
        for card in NoopBorrowedCard.allCases where card != .goals {
            XCTAssertEqual(NoopPageLayout.withdrawn(card.rawValue, foodOn: false), card.page == .fromNutrition, card.rawValue)
            XCTAssertFalse(NoopPageLayout.withdrawn(card.rawValue, foodOn: true), card.rawValue)
        }
        XCTAssertEqual(NoopPageLayout.withdrawn(NoopBorrowedCard.goals.rawValue), !NoopGoalsStore.shared.goalsOn)
    }

    // MARK: The Routines card

    private let now = Date(timeIntervalSince1970: 1_766_664_000)

    private func routine(_ id: String, doneDaysAgo: Int? = nil) -> NoopFitnessSnapshot.Routine {
        .init(id: id, name: id, exercises: 5, sets: 15, lastDone: doneDaysAgo.map { Int(now.timeIntervalSince1970) - $0 * 86_400 })
    }

    private func plan(_ id: String, inDays days: Int) -> RoutineScheduleEntry {
        .init(routineID: id, routineName: id, date: now.addingTimeInterval(Double(days) * 86_400))
    }

    func testTodaysPlanStandsFirst() {
        let made = NoopTodayRoutines(routines: [routine("a"), routine("b"), routine("c", doneDaysAgo: 2)],
                                     plans: [plan("a", inDays: 2), plan("b", inDays: 0)], order: ["c", "a"], now: now)
        XCTAssertEqual(made.lead, .planned("b"))
        XCTAssertEqual(made.others, ["c", "a"], "the rotation's order, without the one shown large")
    }

    func testAPlanDoneTodaySaysSoAndGoesLast() {
        let made = NoopTodayRoutines(routines: [routine("a", doneDaysAgo: 0), routine("b")], plans: [plan("a", inDays: 0)], order: [], now: now)
        XCTAssertEqual(made.lead, .done("a"))
        XCTAssertEqual(made.others, ["b", "a"])
        let second = NoopTodayRoutines(routines: [routine("a", doneDaysAgo: 0), routine("b")],
                                       plans: [plan("a", inDays: 0), plan("b", inDays: 0)], order: [], now: now)
        XCTAssertEqual(second.lead, .planned("b"), "another is still to do")
    }

    func testAFreeDayBetweenPlansIsARestDay() {
        let made = NoopTodayRoutines(routines: [routine("a", doneDaysAgo: 1), routine("b")], plans: [plan("b", inDays: 1)], order: ["a", "b"], now: now)
        XCTAssertEqual(made.lead, .rest(name: "b", date: now.addingTimeInterval(86_400)))
        XCTAssertEqual(made.others, ["a", "b"])
    }

    func testWithoutAPlanTheRotationOrNothing() {
        XCTAssertEqual(NoopTodayRoutines(routines: [routine("a", doneDaysAgo: 1), routine("b")], plans: [], order: ["a", "b"], now: now).lead, .next("b"))
        let plain = NoopTodayRoutines(routines: [routine("a"), routine("b")], plans: [plan("deleted", inDays: 0)], order: [], now: now)
        XCTAssertNil(plain.lead, "a plan whose routine is gone asks for nothing")
        XCTAssertEqual(plain.others, ["a", "b"])
        XCTAssertEqual(NoopTodayRoutines(routines: [], plans: [], order: [], now: now), NoopTodayRoutines(routines: [], plans: [plan("a", inDays: 0)], order: ["a"], now: now))
    }

    // MARK: The Add sheet

    func testEachPageHasItsRowBelowTodaysOwn() {
        let rows = NoopSectionRow.rows(catalog).map(\.topic)
        let pages = rows.filter(NoopSectionTopic.pages.contains)
        XCTAssertEqual(Array(rows.suffix(pages.count)), pages)
        XCTAssertEqual(Set(pages), Set(NoopBorrowedCard.allCases.map(\.page)))
    }
}
