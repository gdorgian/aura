import HealthKit
import XCTest
@testable import NOOP_Staging

final class HealthEntitlementErrorTests: XCTestCase {
    func testAMissingEntitlementIsNotADenial() {
        func refused(_ text: String) -> NSError {
            NSError(domain: HKErrorDomain, code: HKError.errorAuthorizationDenied.rawValue, userInfo: [NSLocalizedDescriptionKey: text])
        }
        XCTAssertTrue(HealthKitBridge.saysEntitlementMissing(refused("Missing com.apple.developer.healthkit entitlement.")))
        XCTAssertFalse(HealthKitBridge.saysEntitlementMissing(refused("Authorization request was denied.")))
    }
}
