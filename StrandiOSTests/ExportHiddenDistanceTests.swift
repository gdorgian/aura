import XCTest
@testable import NOOP_Staging

/// Pins how much of a route the export note says route privacy left out.
final class ExportHiddenDistanceTests: XCTestCase {
    /// Points about 111 m apart along a meridian.
    private let line = (0..<6).map { RouteMath.LatLng(Double($0) * 0.001, 0) }

    func testNothingHiddenIsZero() {
        XCTAssertEqual(SessionExport.hiddenMeters(line, keep: Array(repeating: true, count: 6)), 0)
    }

    func testHiddenEndsCountTheirLegs() {
        // First and last point hidden: the first and last legs leave the file.
        let hidden = SessionExport.hiddenMeters(line, keep: [false, true, true, true, true, false])
        XCTAssertEqual(hidden, 2 * RouteMath.haversineMeters(line[0], line[1]), accuracy: 0.5)
    }

    func testEverythingHiddenIsTheWholeRoute() {
        XCTAssertEqual(SessionExport.hiddenMeters(line, keep: Array(repeating: false, count: 6)),
                       RouteMath.totalMeters(line), accuracy: 0.5)
    }
}
