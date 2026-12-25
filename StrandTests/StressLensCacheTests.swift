import XCTest
@testable import NOOP_Staging
@testable import StrandAnalytics

/// The personal daytime-stress lens is resolved once per local day, not once per surface.
///
/// The drain (#2535, reported on Android and fixed on both): with the lens on, Today showed 09:30 at 22:20
/// while Stress detail showed the current curve fifteen seconds after opening. Both are the same latency.
/// The resolver folds the thirty days BEFORE today, and every surface paid that fold independently, while the
/// card holds its previous curve during a pass, so the morning's curve stayed on screen looking current.
///
/// The span ends YESTERDAY, which is what makes the memo sound: today's heart rate arrives all day and cannot
/// move the key.
///
/// Twin of Kotlin `StressLensCacheTest`.
@MainActor
final class StressLensCacheTests: XCTestCase {

    override func setUp() async throws {
        StressLensCache.shared.clear()
    }

    func testAWarmKeyIsReusedWithoutFolding() async {
        var folds = 0
        let fold: () async -> DaytimeStress.ScoringMode = { folds += 1; return .dayRelative }

        _ = await StressLensCache.shared.resolve("same", fold: fold)
        XCTAssertEqual(folds, 1, "the first resolve must fold")

        _ = await StressLensCache.shared.resolve("same", fold: fold)
        XCTAssertEqual(folds, 1, "an unchanged key must not fold again")
    }

    /// Two callers arriving together fold ONCE.
    ///
    /// On this platform that is not just an optimisation: a MainActor method that awaits is REENTRANT, so the
    /// second caller genuinely does arrive mid-fold, which is the reported sequence (Today's pass running when
    /// detail is opened). Sharing the task is what makes it await the first answer instead of starting a fold.
    func testConcurrentCallersFoldOnceAndTheWaiterReuses() async {
        var folds = 0
        let fold: () async -> DaytimeStress.ScoringMode = {
            folds += 1
            try? await Task.sleep(nanoseconds: 50_000_000)
            return .dayRelative
        }
        async let first = StressLensCache.shared.resolve("same", fold: fold)
        async let second = StressLensCache.shared.resolve("same", fold: fold)
        _ = await (first, second)
        XCTAssertEqual(folds, 1, "the waiter must reuse the in-flight fold rather than start its own")
    }

    func testADifferentKeyStillFolds() async {
        var folds = 0
        let fold: () async -> DaytimeStress.ScoringMode = { folds += 1; return .dayRelative }
        _ = await StressLensCache.shared.resolve("a", fold: fold)
        _ = await StressLensCache.shared.resolve("b", fold: fold)
        XCTAssertEqual(folds, 2, "a moved fingerprint or a new day must re-fold")
    }

    func testClearForcesTheNextResolveToFoldAgain() async {
        var folds = 0
        let fold: () async -> DaytimeStress.ScoringMode = { folds += 1; return .dayRelative }
        _ = await StressLensCache.shared.resolve("same", fold: fold)
        StressLensCache.shared.clear()
        _ = await StressLensCache.shared.resolve("same", fold: fold)
        XCTAssertEqual(folds, 2)
    }

    /// The STORED value is what the second caller gets, not whatever a fresh fold would return.
    ///
    /// The two folds must return DIFFERENT modes for this to prove anything: with both returning
    /// `.dayRelative` the assertion passes even if the memo re-folds every time, which is the shape this
    /// test had on review.
    func testTheStoredModeIsServedRatherThanARefold() async {
        let stored = DaytimeStress.ScoringMode.baselineRelative(
            hr: BaselineState(baseline: 62, spread: 4, nValid: 21, nightsSinceUpdate: 0, status: .trusted),
            rmssd: nil)

        let a = await StressLensCache.shared.resolve("same") { stored }
        XCTAssertEqual(a, stored)

        // A second fold that would answer differently. The memo must never reach it.
        let b = await StressLensCache.shared.resolve("same") { .dayRelative }
        XCTAssertEqual(b, stored, "the warm slot must be served, not the second fold's answer")
    }

    // MARK: - One past day's aggregate

    /// A day stepped back to shares 29 of its 30 days with today's span: those must be served, not read again.
    func testAKeptDayIsServedWithoutReading() async {
        var reads = 0
        let first = await StressLensCache.shared.dayAggregate("day-a", token: "t") { reads += 1; return (hr: 61, rmssd: nil) }
        let second = await StressLensCache.shared.dayAggregate("day-a", token: "t") { reads += 1; return (hr: 99, rmssd: nil) }
        XCTAssertEqual(reads, 1, "a kept day must not be read again")
        XCTAssertEqual(first?.hr, 61)
        XCTAssertEqual(second?.hr, 61, "the kept aggregate must be served, not the second read's answer")
    }

    /// A day with no heart rate is kept as such, so it is not read on every step either.
    func testAnEmptyDayIsKeptToo() async {
        var reads = 0
        let read: () async -> StressLensCache.DayAggregate? = { reads += 1; return nil }
        let first = await StressLensCache.shared.dayAggregate("empty", token: "t", read: read)
        let second = await StressLensCache.shared.dayAggregate("empty", token: "t", read: read)
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(reads, 1)
    }

    /// The token carries the day's fingerprint, so a backfill into that day reads it again.
    func testAChangedTokenReadsAgain() async {
        var reads = 0
        _ = await StressLensCache.shared.dayAggregate("day-a", token: "count:10") { reads += 1; return (hr: 61, rmssd: nil) }
        let again = await StressLensCache.shared.dayAggregate("day-a", token: "count:11") { reads += 1; return (hr: 64, rmssd: nil) }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(again?.hr, 64)
    }

    func testClearDropsKeptDays() async {
        var reads = 0
        let read: () async -> StressLensCache.DayAggregate? = { reads += 1; return (hr: 61, rmssd: nil) }
        _ = await StressLensCache.shared.dayAggregate("day-a", token: "t", read: read)
        StressLensCache.shared.clear()
        _ = await StressLensCache.shared.dayAggregate("day-a", token: "t", read: read)
        XCTAssertEqual(reads, 2)
    }

    /// A span is served with no fingerprint while the raw frontier it resolved under holds.
    func testASettledSpanComesBackWithItsCheck() {
        StressLensCache.shared.settle("span", seq: 7, mode: .dayRelative)
        XCTAssertEqual(StressLensCache.shared.settled("span")?.seq, 7)
        XCTAssertEqual(StressLensCache.shared.settled("span")?.mode, .dayRelative)
        XCTAssertNil(StressLensCache.shared.settled("other"))
        StressLensCache.shared.clear()
        XCTAssertNil(StressLensCache.shared.settled("span"), "a reset drops it")
    }
}
