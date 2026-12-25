import XCTest
@testable import NOOP_Staging

/// A scan still running as the app leaves the screen becomes a targeted connect only when there is a strap to
/// target, the link is down and the user did not disconnect on purpose (upstream #2946).
final class BackgroundScanHandoffTests: XCTestCase {
    private func handsOff(scanning: Bool = true, connected: Bool = false, userDisconnected: Bool = false, known: Bool = true) -> Bool {
        BLEManager.shouldHandOffScanOnBackground(isScanning: scanning, connected: connected,
                                                 intentionalDisconnect: userDisconnected, hasKnownStrap: known)
    }

    func testAScanWithAKnownStrapIsHandedOff() { XCTAssertTrue(handsOff()) }
    func testNoScanNothingToHandOff() { XCTAssertFalse(handsOff(scanning: false)) }
    func testConnectedNothingToHandOff() { XCTAssertFalse(handsOff(connected: true)) }
    func testAfterTheUsersOwnDisconnectTheScanIsLeftAlone() { XCTAssertFalse(handsOff(userDisconnected: true)) }
    func testWithoutAKnownStrapTheScanIsTheOnlyWayToFindOne() { XCTAssertFalse(handsOff(known: false)) }
}
