import XCTest
@testable import StrandTraining

final class RestReadyTests: XCTestCase {
    // The default zones for HRmax 190: 50/60/70/80/90 % → 95, 114, 133, 152, 171.
    private let zones190: [Double] = [95, 114, 133, 152, 171]

    func testThresholdIsWhereZoneTwoStarts() {
        XCTAssertEqual(RestReady.threshold(zoneLowerBounds: zones190), 114)
    }

    func testThresholdRoundsAFractionalEdgeUp() {
        // 0.6 × 187 = 112.2: 112 is under the edge, 113 is not.
        let t = RestReady.threshold(zoneLowerBounds: [93.5, 112.2, 130.9])
        XCTAssertEqual(t, 113)
        XCTAssertTrue(RestReady.isReady(bpm: 112, threshold: t, secondsIntoRest: 30, secondsLeft: 30))
        XCTAssertFalse(RestReady.isReady(bpm: 113, threshold: t, secondsIntoRest: 30, secondsLeft: 30))
    }

    func testNoThresholdWithoutASecondZoneOrAHeartRateEdge() {
        XCTAssertNil(RestReady.threshold(zoneLowerBounds: []))
        XCTAssertNil(RestReady.threshold(zoneLowerBounds: [95]))
        XCTAssertNil(RestReady.threshold(zoneLowerBounds: [0, 0]))
        XCTAssertNil(RestReady.threshold(zoneLowerBounds: [95, .nan]))
    }

    func testReadyUnderTheThresholdNotOnIt() {
        XCTAssertTrue(RestReady.isReady(bpm: 113, threshold: 114, secondsIntoRest: 40, secondsLeft: 50))
        XCTAssertFalse(RestReady.isReady(bpm: 114, threshold: 114, secondsIntoRest: 40, secondsLeft: 50))
    }

    func testNeverReadyBeforeTenSeconds() {
        XCTAssertFalse(RestReady.isReady(bpm: 80, threshold: 114, secondsIntoRest: 9, secondsLeft: 80))
        XCTAssertTrue(RestReady.isReady(bpm: 80, threshold: 114, secondsIntoRest: 10, secondsLeft: 80))
    }

    func testNothingWithoutALiveHeartRateOrAThreshold() {
        XCTAssertFalse(RestReady.isReady(bpm: nil, threshold: 114, secondsIntoRest: 40, secondsLeft: 50))
        XCTAssertFalse(RestReady.isReady(bpm: 0, threshold: 114, secondsIntoRest: 40, secondsLeft: 50))
        XCTAssertFalse(RestReady.isReady(bpm: 100, threshold: nil, secondsIntoRest: 40, secondsLeft: 50))
    }

    func testTheTimerEndingTheRestIsNotAHeartReady() {
        XCTAssertFalse(RestReady.isReady(bpm: 100, threshold: 114, secondsIntoRest: 90, secondsLeft: 0))
        XCTAssertTrue(RestReady.isReady(bpm: 100, threshold: 114, secondsIntoRest: 89, secondsLeft: 1))
    }
}
