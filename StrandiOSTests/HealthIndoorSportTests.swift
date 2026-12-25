import XCTest
import HealthKit
@testable import NOOP_Staging

/// Pins how Aura's indoor sports reach Apple Health: their own activity, marked indoor.
@MainActor
final class HealthIndoorSportTests: XCTestCase {
    func testIndoorSportsMapToTheirActivityAndAreIndoor() {
        XCTAssertEqual(HealthKitBridge.activityType(forSport: "Treadmill run"), .running)
        XCTAssertEqual(HealthKitBridge.activityType(forSport: "Treadmill walk"), .walking)
        XCTAssertEqual(HealthKitBridge.activityType(forSport: "Indoor cycle"), .cycling)
        XCTAssertEqual(HealthKitBridge.activityType(forSport: "Spinning"), .cycling)
        XCTAssertEqual(HealthKitBridge.activityType(forSport: "Pool swim"), .swimming)
        XCTAssertEqual(HealthKitBridge.activityType(forSport: "Row machine"), .rowing)
        for sport in ["Treadmill run", "Treadmill walk", "Indoor cycle", "Spinning", "Pool swim", "Row machine"] {
            XCTAssertEqual(HealthKitBridge.isIndoor(sport: sport), true, sport)
        }
    }

    func testOutdoorSportsAreOutdoorAndOthersSayNothing() {
        XCTAssertEqual(HealthKitBridge.isIndoor(sport: "Running"), false)
        XCTAssertEqual(HealthKitBridge.isIndoor(sport: "Open-water swim"), false)
        XCTAssertNil(HealthKitBridge.isIndoor(sport: "Yoga"))
    }
}
