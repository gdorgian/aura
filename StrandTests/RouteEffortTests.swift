import XCTest
import StrandAnalytics
import WhoopProtocol
@testable import NOOP_Staging

/// A route split by heart-rate zone: each point takes the nearest sample's zone, runs join without gaps.
final class RouteEffortTests: XCTestCase {
    private let zones = HRZones.zones(maxHR: 190)

    private func line(_ n: Int) -> [(lat: Double, lon: Double, ts: Int)] {
        (0..<n).map { (lat: 37 + Double($0) * 0.0001, lon: 23, ts: 1_000 + $0 * 5) }
    }

    func testNoHeartRateMeansThePlainLine() {
        XCTAssertTrue(RouteEffort.runs(points: line(10), hr: [], zones: zones).isEmpty)
    }

    func testOneZoneIsOneRunOverTheWholeLine() {
        let hr = (0..<60).map { HRSample(ts: 1_000 + $0, bpm: 150) }
        let runs = RouteEffort.runs(points: line(10), hr: hr, zones: zones)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].points.count, 10)
    }

    func testAZoneChangeStartsANewRunThatSharesTheBoundaryPoint() {
        let hr = (0..<60).map { HRSample(ts: 1_000 + $0, bpm: $0 < 25 ? 110 : 175) }
        let runs = RouteEffort.runs(points: line(10), hr: hr, zones: zones)
        XCTAssertEqual(runs.count, 2)
        XCTAssertNotEqual(runs[0].zone, runs[1].zone)
        XCTAssertEqual(runs[0].points.last!.lat, runs[1].points.first!.lat)
        XCTAssertEqual(runs.map(\.points.count).reduce(0, +), 11, "one shared point")
    }

    func testAPointFarFromAnySampleKeepsTheZoneBefore() {
        let hr = [HRSample(ts: 1_000, bpm: 150), HRSample(ts: 1_045, bpm: 150)]
        let runs = RouteEffort.runs(points: line(10), hr: hr, zones: zones)
        XCTAssertEqual(runs.count, 1)
    }
}
