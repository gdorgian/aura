import XCTest
import Foundation
@testable import NOOP_Staging

/// #127 manual HRV reading: the 60-second capture window and where the reading is stored. The
/// analysis maths live in (and are tested by) `HRVAnalyzer`.
final class HRVSnapshotTests: XCTestCase {

    // MARK: - Capture window (monotonic deadline)

    func testRemainingSecondsDerivesFromElapsedTime() {
        XCTAssertEqual(HRVSnapshot.remainingSeconds(elapsedMs: 0), 60)
        XCTAssertEqual(HRVSnapshot.remainingSeconds(elapsedMs: 1_000), 59)
        XCTAssertEqual(HRVSnapshot.remainingSeconds(elapsedMs: 59_999), 1)
        XCTAssertEqual(HRVSnapshot.remainingSeconds(elapsedMs: 60_000), 0)
    }

    func testACallbackDelayedPastTheDeadlineFinishesImmediately() {
        // A delayed callback at 75 s jumps to done — no decrementing a stale counter.
        XCTAssertEqual(HRVSnapshot.remainingSeconds(elapsedMs: 75_000), 0)
    }

    func testIngestWindowClosesExactlyAtTheDeadline() {
        XCTAssertTrue(HRVSnapshot.captureWindowOpen(elapsedMs: 0))
        XCTAssertTrue(HRVSnapshot.captureWindowOpen(elapsedMs: 59_999))
        XCTAssertFalse(HRVSnapshot.captureWindowOpen(elapsedMs: 60_000))
        XCTAssertFalse(HRVSnapshot.captureWindowOpen(elapsedMs: 75_000))
    }

    // MARK: - Stored key and source

    func testSnapshotKeyAndSourceAreStable() {
        // Saved readings are stored under these strings; changing either orphans every earlier one.
        XCTAssertEqual(HRVSnapshot.metricKey, "hrv_snapshot")
        XCTAssertEqual(HRVSnapshot.sourceId, "manual-hrv")
    }
}
