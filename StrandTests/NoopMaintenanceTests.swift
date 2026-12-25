import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// The maintenance card's lose, keep and gain targets.
final class NoopMaintenanceTests: XCTestCase {

    func testLoseAndGainMoveByTheEnergyInAWeekOfChange() {
        XCTAssertEqual(NoopMaintenance.target(2_500, kgPerWeek: -0.5, kcalPerKg: 7_700), 1_950, accuracy: 0.5)
        XCTAssertEqual(NoopMaintenance.target(2_500, kgPerWeek: 0.25, kcalPerKg: 7_700), 2_775, accuracy: 0.5)
        XCTAssertEqual(NoopMaintenance.target(2_500, kgPerWeek: 0, kcalPerKg: 7_700), 2_500)
    }

    func testALeanerBodyNeedsASmallerCutForTheSameLoss() {
        let lean = NoopMaintenance.target(2_500, kgPerWeek: -0.5, kcalPerKg: 5_500)
        let heavy = NoopMaintenance.target(2_500, kgPerWeek: -0.5, kcalPerKg: 8_000)
        XCTAssertGreaterThan(lean, heavy)
    }
}
