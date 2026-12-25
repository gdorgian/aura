import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// The Sober page's own promises: a slip can be undone whole, an urge is saved at the tap, and a running counter keeps a
/// card on Today.
@MainActor
final class SoberPageTests: XCTestCase {
    private var saved: [String: Any?] = [:]
    private let keys = [NoopSoberTodayCard.placedKey, "noop.layout.today.offered.detox", "noop.layout.today",
                        "noop.layout.today.known", "noop.layout.today.version"]

    override func setUp() {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        for key in keys { UserDefaults.standard.set(saved[key] ?? nil, forKey: key) }
    }

    private func repository() async throws -> (Repository, WhoopStore, DetoxLog.State) {
        let repo = Repository(deviceId: "my-whoop")
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let start = Date().addingTimeInterval(-23 * 86_400)
        _ = await repo.startDetox(.kind(.alcohol), setup: .init(), day: Repository.localDayKey(start), start: start)
        let running = await repo.runningDetoxes()
        return (repo, store, try XCTUnwrap(running.first))
    }

    private func rows(_ store: WhoopStore, _ item: String) async throws -> [LogEntryRow] {
        try await store.logEntries(deviceId: LogBook.deviceId, items: [item], from: "0000-01-01", to: "9999-12-31")
    }

    /// Waits for a write a tap started.
    private func eventually(_ what: String, _ check: () async throws -> Bool) async throws {
        for _ in 0..<100 {
            if try await check() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail(what)
    }

    private func undo() throws { try XCTUnwrap(NoopToastCenter.shared.current?.actions.first).run() }

    func testAnUrgeIsSavedAtTheTap() async throws {
        let (repo, store, counter) = try await repository()
        let urge = NoopSoberUrge(counter: counter, of: [counter], repo: repo)
        try await eventually("the urge has a row before anything is answered") { try await self.rows(store, DetoxLog.urgeItem).count == 1 }
        urge.answer(true)
        try await eventually("the answer is on the same row") { try await self.rows(store, DetoxLog.urgeItem).first?.answer == true }
        let slips = try await rows(store, DetoxLog.slipItem)
        XCTAssertTrue(slips.isEmpty)
    }

    func testUndoAfterAnUrgeTakesTheSlipAndKeepsTheUrge() async throws {
        let (repo, store, counter) = try await repository()
        let urge = NoopSoberUrge(counter: counter, of: [counter], repo: repo)
        urge.answer(false)
        urge.slip(kept: false, at: Date(), trigger: .stress)
        try await eventually("the slip is saved, and what set it off is on the urge") {
            let slips = try await self.rows(store, DetoxLog.slipItem), urges = try await self.rows(store, DetoxLog.urgeItem)
            return slips.count == 1 && urges.count == 1 && urges.first?.unit == SoberUrge.Trigger.stress.rawValue && urges.first?.answer == false
        }
        try undo()
        try await eventually("the slip is gone and the urge has no answer") {
            let slips = try await self.rows(store, DetoxLog.slipItem), urges = try await self.rows(store, DetoxLog.urgeItem)
            return slips.isEmpty && urges.count == 1 && urges.first?.answer == nil && urges.first?.unit == nil
        }
        let after = await repo.runningDetoxes()
        XCTAssertEqual(after.first?.days(now: Int(Date().timeIntervalSince1970)), 23)
    }

    func testUndoOfASlipFromThePageLeavesNothing() async throws {
        let (repo, store, counter) = try await repository()
        await repo.saveSoberSlip(counter, kept: true, at: Date(), trigger: .bored)
        let noted = await repo.runningDetoxes()
        XCTAssertEqual(noted.first?.days(now: Int(Date().timeIntervalSince1970)), 23, "a noted slip keeps the count")
        try undo()
        try await eventually("both rows are gone") {
            let slips = try await self.rows(store, DetoxLog.slipItem), urges = try await self.rows(store, DetoxLog.urgeItem)
            return slips.isEmpty && urges.isEmpty
        }
    }

    /// The slip and the row that says what was going on share an id, so everything that reads them counts one event.
    func testASlipWithATriggerIsOneEvent() async throws {
        let (repo, _, counter) = try await repository()
        await repo.saveSoberSlip(counter, kept: false, at: Date().addingTimeInterval(-60), trigger: .stress)
        let shown = await repo.soberShown()
        XCTAssertEqual(shown.moments[counter.id]?.count, 1)
        XCTAssertEqual(shown.moments[counter.id]?.first?.kind, .slip)
    }

    /// Sober left Nutrition on 22 Dec 2026: a wearer who once turned the Today card down still finds the counter.
    func testARunningCounterGetsItsCardOnceEvenAfterADeclinedOffer() {
        let catalog = NoopAct2Screens.todaySections
        UserDefaults.standard.set(false, forKey: NoopSoberTodayCard.placedKey)
        UserDefaults.standard.set(true, forKey: "noop.layout.today.offered.detox")
        NoopPageLayout(page: "today", catalog: catalog).save(["day", "logged"])
        NoopSoberTodayCard.placeOnce()
        XCTAssertEqual(NoopPageLayout(page: "today", catalog: catalog).order.filter { ["day", "detox", "logged"].contains($0) }, ["day", "detox", "logged"])
        NoopPageLayout(page: "today", catalog: catalog).save(["day", "logged"])
        NoopSoberTodayCard.placeOnce()
        XCTAssertFalse(NoopPageLayout(page: "today", catalog: catalog).order.contains("detox"), "taken off, it stays off")
    }

    func testTheOldDoorsLeadToThePage() {
        XCTAssertFalse(NoopNutritionScreen.sections.contains { $0.id == "intake-detox" })
        XCTAssertTrue(NoopAct2Screens.todaySections.contains { $0.id == "detox" })
        XCTAssertEqual(NoopFourthTab.sober.route, .sober)
        XCTAssertEqual(NoopRoute(rawValue: "sober"), .sober)
        XCTAssertEqual(WidgetLink(route: "sober-urge", item: "detox-1").item, "detox-1")
    }
}
