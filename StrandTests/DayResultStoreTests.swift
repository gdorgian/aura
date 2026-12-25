import XCTest
@testable import NOOP_Staging

/// Stored day results: a page shows what is kept at once, so what is kept must come back as it was written,
/// across a new store on the same files (a relaunch), and must go when the data it came from goes.
@MainActor
final class DayResultStoreTests: XCTestCase {
    private struct Value: Codable, Equatable { var level: Double }

    private func store() -> DayResultStore<Value> { DayResultStore(name: "test-day-results", version: 1) }

    override func setUp() async throws { store().removeAll() }
    override func tearDown() async throws { store().removeAll() }

    func testAKeptDayComesBackWithItsToken() {
        let s = store()
        XCTAssertNil(s.entry("2026-12-01"))
        s.keep("2026-12-01", token: "t1", value: Value(level: 1.4))
        XCTAssertEqual(s.entry("2026-12-01")?.token, "t1")
        XCTAssertEqual(s.entry("2026-12-01")?.value, Value(level: 1.4))
    }

    /// A scored day with nothing to show is an entry too: it is not asked again while its token holds.
    func testADayWithNothingToShowIsKept() {
        let s = store()
        s.keep("2026-12-01", token: "t1", value: nil)
        let entry = s.entry("2026-12-01")
        XCTAssertNotNil(entry)
        XCTAssertNil(entry?.value)
    }

    func testANewStoreReadsWhatAnEarlierOneWrote() {
        let first = store()
        first.keep("2026-12-01", token: "t1", value: Value(level: 2))
        first.keep("2026-12-01", token: "t2", value: Value(level: 3))
        // The write is off the main thread; a removeAll on a fresh store would wait for it, and so does this.
        let written = expectation(description: "written")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { written.fulfill() }
        wait(for: [written], timeout: 2)
        let second = store()
        XCTAssertEqual(second.entry("2026-12-01")?.token, "t2")
        XCTAssertEqual(second.entry("2026-12-01")?.value, Value(level: 3))
    }

    func testRemoveAllDropsMemoryAndDisk() {
        let s = store()
        s.keep("2026-12-01", token: "t1", value: Value(level: 2))
        s.removeAll()
        XCTAssertNil(s.entry("2026-12-01"))
        XCTAssertNil(store().entry("2026-12-01"))
    }

    /// A reset of the app's data clears every kind, including what a live store holds in memory.
    func testClearAllReachesALiveStore() {
        let s = store()
        s.keep("2026-12-01", token: "t1", value: Value(level: 2))
        s.removeAll()   // nothing of this test left on disk for clearAll to race with
        s.keep("2026-12-02", token: "t1", value: Value(level: 2))
        let written = expectation(description: "written")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { written.fulfill() }
        wait(for: [written], timeout: 2)
        DayResults.clearAll()
        XCTAssertNil(s.entry("2026-12-02"))
    }
}
