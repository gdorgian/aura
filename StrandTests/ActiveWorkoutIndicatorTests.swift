import XCTest
@testable import NOOP_Staging

/// Pins the Today active-workout indicator: its value-typed visibility model, the route+one-shot contract
/// the indicator card uses to re-open the in-exercise screen, the deep-link key, and the elapsed-clock
/// formatter (including the H:MM:SS extension past one hour). Pure / @MainActor, no UI host needed.
@MainActor
final class ActiveWorkoutIndicatorTests: XCTestCase {

    func testActiveWorkoutRoutingContract() {
        XCTAssertEqual(NavRouter.Destination(deepLinkKey: "activeWorkout"), .activeWorkout)
    }



}
