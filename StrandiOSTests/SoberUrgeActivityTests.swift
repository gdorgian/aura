import ActivityKit
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// The Live Activity of an urge: what it holds, when it ends, and that "Passed" counts once.
@MainActor
final class SoberUrgeActivityTests: XCTestCase {
    override func tearDown() async throws {
        NoopNavigation.app.soberUrge = nil
        await SoberUrgeActivity.shared.end().value
        SoberOutside.save(nil)
    }

    private func repository() async throws -> (Repository, WhoopStore, DetoxLog.State) {
        let repo = Repository(deviceId: "my-whoop")
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let start = Date().addingTimeInterval(-23 * 86_400)
        _ = await repo.startDetox(.kind(.alcohol), setup: .init(), day: Repository.localDayKey(start), start: start)
        let shown = await repo.soberShown()
        await SoberStore.shared.reload(repo)
        return (repo, store, try XCTUnwrap(shown.counters.first))
    }

    private func urges(_ store: WhoopStore) async throws -> [LogEntryRow] {
        try await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.urgeItem], from: "0000-01-01", to: "9999-12-31")
    }

    private var up: Bool {
        AuraBannerFocus.shared.urge != nil || Activity<SoberUrgeActivityAttributes>.activities.contains { $0.activityState == .active || $0.activityState == .stale }
    }

    func testItHoldsNothingOfTheHabit() throws {
        let row = SoberUrge.row(.kind(.alcohol), at: Date(timeIntervalSince1970: 1_800_000_000), day: "2027-01-15"), state = SoberUrgeActivity.state(row)
        let text = String(decoding: try JSONEncoder().encode(state), as: UTF8.self).lowercased()
        for word in ["alcohol", "sober", "detox"] { XCTAssertFalse(text.contains(word), text) }
        XCTAssertEqual(state.until.timeIntervalSince(state.startedAt), 30 * 60)
        XCTAssertEqual(DetoxLog.urgeItem + "-" + state.urge, row.id)
    }

    /// By the page's own calls, read from this test's own store: a break, the end and a deletion each end it.
    func testItEndsWithItsCounterOrAnAnswer() async throws {
        let (repo, _, counter) = try await repository(), key = counter.target.key
        func over(_ answer: Bool? = nil, rested: Bool = false) async -> Bool {
            SoberUrgeActivity.isOver(answer: answer, target: key, shown: await repo.soberShown(), rested: rested)
        }
        var ended = await over()
        XCTAssertFalse(ended)
        ended = await over(true)
        XCTAssertTrue(ended, "it passed")
        ended = await over(false)
        XCTAssertTrue(ended, "had some")
        await repo.restDetox(counter.id, true)
        ended = await over()
        XCTAssertTrue(ended, "put on a break")
        ended = await over(rested: true)
        XCTAssertFalse(ended, "already on one when the urge came")
        await repo.restDetox(counter.id, false)
        await repo.stopDetox(counter.row)
        ended = await over()
        XCTAssertTrue(ended, "ended")
        let (other, _, second) = try await repository()
        await other.deleteDetox(second.row)
        ended = SoberUrgeActivity.isOver(answer: nil, target: second.target.key, shown: await other.soberShown(), rested: true)
        XCTAssertTrue(ended, "deleted")
    }

    /// The same with a real activity, where the phone allows one.
    func testDeletingTheCounterTakesTheActivityAway() async throws {
        let (repo, _, counter) = try await repository()
        let urge = NoopSoberUrge(counter: counter, of: [counter], repo: repo)
        await urge.settled()
        await SoberUrgeActivity.shared.follow(repo)
        try XCTSkipUnless(up, "Live Activities are off on this phone, or Aura is not in front")
        await repo.deleteDetox(counter.row)
        await SoberStore.shared.reload(repo)
        await SoberUrgeActivity.shared.follow(repo)
        for _ in 0..<100 where up { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(up)
    }

    /// Aura closed since: the banner's own number finds the row, and a second tap changes nothing.
    func testPassedFromTheBannerCountsOnce() async throws {
        let (repo, store, counter) = try await repository()
        let urge = NoopSoberUrge(counter: counter, of: [counter], repo: repo)
        await urge.settled()
        let number = SoberUrge.number(urge.row.id)
        await SoberUrgeActivity.shared.pass(number, repo: repo)
        let first = try await urges(store)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.answer, true)
        XCTAssertNotNil(first.first?.end)
        await SoberUrgeActivity.shared.pass(number, repo: repo)
        let second = try await urges(store)
        XCTAssertEqual(second, first)
        await SoberUrgeActivity.shared.pass("nothing", repo: repo)
        let third = try await urges(store)
        XCTAssertEqual(third.count, 1, "an urge that is not there writes nothing")
    }

    /// With the urge screen still open, "Passed" answers that one, and the screen says so.
    func testPassedAnswersTheUrgeOnScreen() async throws {
        let (repo, store, counter) = try await repository()
        let urge = NoopSoberUrge(counter: counter, of: [counter], repo: repo)
        NoopNavigation.app.soberUrge = urge
        await SoberUrgeActivity.shared.pass(SoberUrge.number(urge.row.id), repo: repo)
        XCTAssertEqual(urge.step, .passed)
        let rows = try await urges(store)
        XCTAssertEqual(rows.map(\.answer), [true])
    }

    /// "Open" goes on with the same urge: no second row.
    func testOpenGoesOnWithTheSameUrge() async throws {
        let (repo, store, counter) = try await repository()
        let first = NoopSoberUrge(counter: counter, of: [counter], repo: repo)
        first.leave()
        await first.settled()
        let row = try await urges(store)[0]
        XCTAssertNotNil(row.end)
        let again = NoopSoberUrge(again: row, counter: counter, of: [counter], repo: repo)
        await again.settled()
        let rows = try await urges(store)
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows[0].end)
        XCTAssertEqual(Int(again.started.timeIntervalSince1970), row.start)
    }
}
