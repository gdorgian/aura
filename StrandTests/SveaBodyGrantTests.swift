import XCTest
@testable import NOOP_Staging

/// Weight, body composition and VO₂ max reach Svea only under the Body grant, off by default.
final class SveaBodyGrantTests: XCTestCase {
    func testBodyMarkersNeedTheBodyGrant() {
        for key in ["weight", "body_fat", "lean_mass", "vo2max", "vo2max_est"] {
            XCTAssertEqual(SveaDataGrantPolicy.grantForMetric(key), .body, key)
        }
        XCTAssertEqual(SveaDataGrantPolicy.grantForMetric("hrv"), .vitals)
    }

    func testBodyIsOffByDefault() {
        XCTAssertFalse(SveaDataGrants.personalDefault.allows(.body))
    }
}
