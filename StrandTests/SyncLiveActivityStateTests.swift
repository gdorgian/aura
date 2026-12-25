import XCTest
@testable import NOOP_Staging

/// The strap-sync Live Activity's words and phase (`SyncActivityCopy`). `exitBackfilling` raises
/// `lastSyncError` only when the idle watchdog ended the offload, so its presence is the one honest
/// "interrupted" signal; anything else completed. A zero backlog is dropped, as `SyncChipState` drops it.
final class SyncLiveActivityStateTests: XCTestCase {

    func testCompletedWithChunksReadsSyncedWithCount() {
        let line = SyncActivityCopy.final(lastSyncError: nil, chunks: 12)
        XCTAssertEqual(line.phase, .done)
        XCTAssertEqual(line.chunks, 12)
        XCTAssertTrue(line.status.contains("12"))
        XCTAssertNil(line.detail)
    }

    func testCompletedWithNothingPulledReadsSyncedAlone() {
        let line = SyncActivityCopy.final(lastSyncError: nil, chunks: 0)
        XCTAssertEqual(line.phase, .done)
        XCTAssertFalse(line.status.contains("0"))
    }

    func testWatchdogErrorReadsInterruptedAndKeepsTheCount() {
        let line = SyncActivityCopy.final(lastSyncError: "Sync interrupted", chunks: 3)
        XCTAssertEqual(line.phase, .interrupted)
        XCTAssertEqual(line.chunks, 3)
        XCTAssertNotNil(line.detail)
    }

    func testSyncingWithNoChunksYetClaimsNoCount() {
        let line = SyncActivityCopy.syncing(chunks: 0, pagesBehind: nil)
        XCTAssertEqual(line.phase, .syncing)
        XCTAssertFalse(line.status.contains("0"))
        XCTAssertNil(line.detail)
    }

    func testSyncingCarriesTheBacklogButDropsZero() {
        XCTAssertNotNil(SyncActivityCopy.syncing(chunks: 3, pagesBehind: 120).detail)
        XCTAssertNil(SyncActivityCopy.syncing(chunks: 3, pagesBehind: 0).detail)
    }

    /// A backlog of known size shows its share; the chunk count and the pages behind give way to it.
    func testABacklogShowsItsShareTimeLeftAndPlaceInTime() throws {
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        let shown = try XCTUnwrap(HistoryCatchUpStore.Shown(percent: 42, minutesLeft: 5, reached: today, now: now))
        let line = SyncActivityCopy.syncing(chunks: 120, pagesBehind: 900, catchUp: shown)
        XCTAssertEqual(line.status, "Syncing… 42%")
        XCTAssertEqual(line.detail, "About 5 min left · Read up to \(AppClock.hourMinute(today))")
        XCTAssertEqual(line.chunks, 120)
    }

    func testABacklogOfUnknownSizeClaimsNoShare() throws {
        let shown = try XCTUnwrap(HistoryCatchUpStore.Shown(percent: nil, minutesLeft: 5, reached: Date()))
        let line = SyncActivityCopy.syncing(chunks: 3, pagesBehind: nil, catchUp: shown)
        XCTAssertEqual(line.status, "Syncing…")
        XCTAssertEqual(line.detail, shown.reached)
        XCTAssertNil(shown.timeLeft)
        XCTAssertNil(HistoryCatchUpStore.Shown(percent: 0, minutesLeft: nil, reached: nil))
    }

    func testTheTimeLeftReadsInMinutesThenHours() {
        func left(_ minutes: Int) -> String? {
            HistoryCatchUpStore.Shown(percent: 10, minutesLeft: minutes, reached: nil)?.timeLeft
        }
        XCTAssertEqual(left(1), "About 1 min left")
        XCTAssertEqual(left(55), "About 55 min left")
        XCTAssertEqual(left(60), "About 1 h left")
        XCTAssertEqual(left(90), "About 1.5 h left")
    }
}

/// The backlog's progress as the Bluetooth layer feeds it: one measure over reconnects and app launches, nothing
/// for an everyday sync.
@MainActor
final class HistoryCatchUpStoreTests: XCTestCase {
    private let suite = "HistoryCatchUpStoreTests"
    private var defaults: UserDefaults!
    private let now = Date()

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func range(_ store: HistoryCatchUpStore, at page: Int, behind: Int, newest: TimeInterval? = 0) {
        store.rangeArrived(.init(write: page + behind, acknowledged: page, capacity: 131_072),
                           newestUnix: newest.map { Int(now.timeIntervalSince1970 + $0) }, strap: "AA", now: now)
    }

    /// Chunks of five pages, one a second.
    private func read(_ store: HistoryCatchUpStore, from page: Int, seconds: Int, at uptime: TimeInterval, behindHours: Double = 24) {
        for s in 1...seconds {
            store.chunkSaved(page: UInt32(page + s * 5), newestTs: Int(now.timeIntervalSince1970 - behindHours * 3_600) + s,
                             at: uptime + Double(s), now: now)
        }
    }

    func testAnEverydaySyncShowsNothing() {
        let store = HistoryCatchUpStore(defaults: defaults)
        range(store, at: 1_000, behind: 100)
        read(store, from: 1_000, seconds: 19, at: 0, behindHours: 0.5)
        XCTAssertNil(store.shown)
    }

    func testABacklogGoesOnAfterAReconnectAndAnAppLaunch() {
        var store = HistoryCatchUpStore(defaults: defaults)
        range(store, at: 1_000, behind: 1_000)
        read(store, from: 1_000, seconds: 91, at: 0)
        XCTAssertEqual(store.shown?.percent, 45)
        XCTAssertEqual(store.shown?.timeLeft, "About 2 min left")
        store.linkEnded()
        XCTAssertNil(store.shown)

        store = HistoryCatchUpStore(defaults: defaults)
        range(store, at: 1_455, behind: 560)
        read(store, from: 1_455, seconds: 1, at: 5_000)
        XCTAssertEqual(store.shown?.percent, 45)
        XCTAssertNil(store.shown?.timeLeft)
        read(store, from: 1_460, seconds: 111, at: 5_001)
        XCTAssertNil(store.shown, "finished")
        store.linkEnded()
        XCTAssertNil(defaults.data(forKey: "sync.catchUp.aa"))
    }

    func testAFutureOrMissingNewestRecordGivesNoShare() {
        for newest: TimeInterval? in [30 * 86_400, nil] {
            let store = HistoryCatchUpStore(defaults: defaults)
            range(store, at: 1_000, behind: 1_000, newest: newest)
            read(store, from: 1_000, seconds: 20, at: 0)
            XCTAssertNil(store.shown?.percent)
            XCTAssertNil(store.shown?.timeLeft)
            XCTAssertNotNil(store.shown?.reached)
        }
    }

    func testTheTimeLeftGoesWhenTheStrapStops() {
        let store = HistoryCatchUpStore(defaults: defaults)
        range(store, at: 1_000, behind: 1_000)
        read(store, from: 1_000, seconds: 91, at: 0)
        XCTAssertNotNil(store.shown?.timeLeft)
        store.checkStall(at: 125)
        XCTAssertNil(store.shown?.timeLeft)
        XCTAssertEqual(store.shown?.percent, 45)
    }

    func testTheStrapsCaughtUpWordEndsIt() {
        let store = HistoryCatchUpStore(defaults: defaults)
        range(store, at: 1_000, behind: 1_000)
        read(store, from: 1_000, seconds: 20, at: 0)
        store.chunkSaved(page: .max, newestTs: nil, at: 21, now: now)
        XCTAssertNil(store.shown)
    }
}
