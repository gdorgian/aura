import XCTest
@testable import StrandDesign

/// The performance half of the motion gate: how fast a loop may tick.
@MainActor
final class PerformanceGateTests: XCTestCase {

    func testDecorativeLoopsNeverRunAtProMotionRates() {
        let gate = NoopMotionState.shared
        let expected = gate.isCritical ? 1.0 / 10.0 : gate.isHot ? 1.0 / 15.0
            : (gate.isWarm || gate.isLowPower) ? 1.0 / 30.0 : 1.0 / 60.0
        XCTAssertEqual(gate.frameInterval(1.0 / 120.0), expected, accuracy: 1e-9)
        XCTAssertEqual(gate.frameInterval(1.0), 1.0, "a slower request stays slower")
    }

    /// Heat and Low Power slow motion; they never stop it. Only Reduce Motion, the in-app
    /// quiet switch, the background and a covered window still it.
    func testHeatAndLowPowerNeverStillMotion() {
        let gate = NoopMotionState.shared
        let stillWithoutHeat = gate.quietMotion || gate.windowObscured || gate.inactive
        XCTAssertEqual(gate.poseStill(false), stillWithoutHeat)
        XCTAssertEqual(gate.heroStill(false), stillWithoutHeat)
        XCTAssertTrue(gate.poseStill(true), "Reduce Motion still stills")
    }
}
