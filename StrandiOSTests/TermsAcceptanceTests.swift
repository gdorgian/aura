#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// 2.3 only renamed the app: someone who accepted 2.2 keeps using Aura without the gate, while a fresh install
/// and anyone on an older version still see it.
final class TermsAcceptanceTests: XCTestCase {

    func testAcceptanceOf2_2CoversTheCurrentTerms() {
        XCTAssertTrue(Terms.isAccepted("2.2"))
        XCTAssertTrue(Terms.isAccepted(Terms.currentVersion))
    }

    func testFreshInstallStillSeesTheGate() {
        XCTAssertFalse(Terms.isAccepted(nil))
        XCTAssertFalse(Terms.isAccepted(""))
    }

    func testOlderAcceptanceStillSeesTheGate() {
        XCTAssertFalse(Terms.isAccepted("2.1"))
        XCTAssertFalse(Terms.isAccepted("1.1"))
    }
}
#endif
