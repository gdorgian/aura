import XCTest
@testable import NOOP_Staging

/// The 5/MG charges in bursts on its pack and its BATTERY_LEVEL bit reads 0 throughout (3 Nov 2026 capture).
@MainActor
final class ChargeEdgeTests: XCTestCase {

    func testBatteryBitNoLongerWritesOnceAnEdgeIsSeen() {
        let state = LiveState()
        state.batteryLevelChargingBit(true)
        XCTAssertEqual(state.charging, true)
        state.chargeEdge(.on)
        state.batteryLevelChargingBit(false)
        XCTAssertEqual(state.charging, true)
    }

    func testOffThatClosesABurstHoldsThroughThePause() {
        let state = LiveState()
        let now = Date()
        state.chargeEdge(.packConnected, at: now.addingTimeInterval(-600))
        state.chargeEdge(.on, at: now.addingTimeInterval(-420))
        state.chargeEdge(.off, at: now)
        XCTAssertEqual(state.charging, true)
    }

    func testPackRemovedClearsAtOnce() {
        let state = LiveState()
        state.chargeEdge(.on)
        state.chargeEdge(.packRemoved)
        XCTAssertEqual(state.charging, false)
        state.chargeEdge(.off)
        XCTAssertEqual(state.charging, false)
    }

    func testOffWithNoBurstSeenClears() {
        let state = LiveState()
        state.chargeEdge(.off)
        XCTAssertEqual(state.charging, false)
    }

    func testReplayedOffOlderThanTheHoldClears() {
        let state = LiveState()
        let now = Int(Date().timeIntervalSince1970)
        state.seedChargeEdges([(now - 3_600, "BATTERY_PACK_CONNECTED(21)"), (now - 3_500, "CHARGING_ON(7)"),
                               (now - 3_100, "CHARGING_OFF(8)")])
        XCTAssertEqual(state.charging, false)
    }

    func testReplayedBurstInProgressReadsCharging() {
        let state = LiveState()
        let now = Int(Date().timeIntervalSince1970)
        state.seedChargeEdges([(now - 1_200, "BATTERY_PACK_CONNECTED(21)"), (now - 1_100, "CHARGING_ON(7)"),
                               (now - 680, "CHARGING_OFF(8)"), (now - 380, "CHARGING_ON(7)")])
        XCTAssertEqual(state.charging, true)
        XCTAssertTrue(state.chargeEdgeSeen)
    }
}
