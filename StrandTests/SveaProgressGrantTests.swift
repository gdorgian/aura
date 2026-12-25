import XCTest
@testable import NOOP_Staging

/// Svea's progress reader (17 Dec 2026): offered with the sleep or the effort grant, read-only, and never a write.
final class SveaProgressGrantTests: XCTestCase {
    func testOfferedWithSleepOrEffort() {
        XCTAssertFalse(SveaDataGrantPolicy.mayOffer(.progress, grants: SveaDataGrants(allowed: [.journal])))
        XCTAssertTrue(SveaDataGrantPolicy.mayOffer(.progress, grants: SveaDataGrants(allowed: [.sleep])))
        XCTAssertTrue(SveaDataGrantPolicy.mayOffer(.progress, grants: SveaDataGrants(allowed: [.effort])))
    }

    func testItNeverWaitsForAConfirmCard() {
        XCTAssertFalse(CoachPendingWrite.tools.contains(CoachTool.progress.rawValue))
    }
}
