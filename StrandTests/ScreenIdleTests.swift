import XCTest
@testable import NOOP_Staging

/// `ScreenIdle` tracks independent keep-awake holders by reason, because the platform idle-timer flag is a
/// single process-wide boolean: a strap sync finishing must not release the hold a breathing session or a
/// workout still needs, and vice versa. The platform write is a no-op on macOS, so this pins the hold set.
@MainActor
final class ScreenIdleTests: XCTestCase {
    private func releaseAll() {
        ScreenIdle.hold(.session, false)
        ScreenIdle.hold(.strapSync, false)
        ScreenIdle.hold(.scale, false)
    }

    func testSyncEndingKeepsASessionHold() {
        releaseAll()
        ScreenIdle.keepAwake(true)
        ScreenIdle.hold(.strapSync, true)
        ScreenIdle.hold(.strapSync, false)
        XCTAssertTrue(ScreenIdle.isHeld)
        ScreenIdle.keepAwake(false)
        XCTAssertFalse(ScreenIdle.isHeld)
    }

    func testSessionEndingKeepsASyncHold() {
        releaseAll()
        ScreenIdle.hold(.strapSync, true)
        ScreenIdle.keepAwake(true)
        ScreenIdle.keepAwake(false)
        XCTAssertTrue(ScreenIdle.isHeld)
        ScreenIdle.hold(.strapSync, false)
        XCTAssertFalse(ScreenIdle.isHeld)
    }

    func testMeasureNowEndingKeepsTheOtherHolds() {
        for other in [ScreenIdle.Reason.session, .strapSync, .workout, .timer] {
            releaseAll()
            ScreenIdle.hold(other, true)
            ScreenIdle.hold(.scale, true)
            ScreenIdle.hold(.scale, false)
            XCTAssertTrue(ScreenIdle.isHeld, "\(other)")
            ScreenIdle.hold(other, false)
            XCTAssertFalse(ScreenIdle.isHeld)
        }
    }

    #if os(iOS)
    /// Awake only until the scale answers: a result, a time-out, a question and an error all let the phone lock.
    func testMeasureNowHoldsTheScreenOnlyWhileItWaitsForTheScale() {
        XCTAssertEqual(NoopMeasureNowSheet.Stage.allCases.filter(\.waitsForScale), [.ready, .weighing, .composition, .heart])
    }
    #endif

    func testRepeatedReleaseIsHarmless() {
        releaseAll()
        ScreenIdle.hold(.strapSync, false)
        ScreenIdle.keepAwake(false)
        XCTAssertFalse(ScreenIdle.isHeld)
    }
}
