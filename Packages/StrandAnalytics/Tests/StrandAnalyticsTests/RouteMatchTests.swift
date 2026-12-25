import XCTest
@testable import StrandAnalytics

final class RouteMatchTests: XCTestCase {
    /// A square loop of `side` metres starting at the south-west corner, a point every 10 m, shifted by
    /// `jitter` metres north and east (GPS on another day).
    private func loop(side: Double = 1_000, jitter: Double = 0, origin: (Double, Double) = (37.97, 23.72)) -> [RouteMatch.Point] {
        let dLat = 1 / 111_195.0, dLon = 1 / (111_195.0 * cos(origin.0 * .pi / 180))
        var pts: [RouteMatch.Point] = []
        let n = Int(side / 10)
        let corners: [(Double, Double)] = [(0, 0), (1, 0), (1, 1), (0, 1), (0, 0)]
        for c in 0..<4 {
            let (a, b) = (corners[c], corners[c + 1])
            for i in 0..<n {
                let f = Double(i) / Double(n)
                let north = (a.0 + (b.0 - a.0) * f) * side + jitter, east = (a.1 + (b.1 - a.1) * f) * side + jitter
                pts.append(.init(lat: origin.0 + north * dLat, lon: origin.1 + east * dLon))
            }
        }
        pts.append(pts[0])
        return pts
    }

    func testTheSameLoopOnAnotherDayMatches() {
        XCTAssertTrue(RouteMatch.same(loop(), loop(jitter: 15)))
    }

    func testTheSameLoopRunTheOtherWayMatches() {
        XCTAssertTrue(RouteMatch.same(loop(), loop(jitter: 10).reversed()))
    }

    func testABiggerLoopFromTheSameStartDoesNotMatch() {
        XCTAssertFalse(RouteMatch.same(loop(side: 1_000), loop(side: 1_300)))
    }

    func testTheSameLengthElsewhereDoesNotMatch() {
        XCTAssertFalse(RouteMatch.same(loop(), loop(origin: (37.99, 23.75))))
    }

    func testAParallelStreetTooFarAwayDoesNotMatch() {
        XCTAssertFalse(RouteMatch.same(loop(), loop(jitter: 120)))
    }

    func testResampleKeepsLength() {
        let l = loop()
        XCTAssertEqual(RouteMatch.length(RouteMatch.resample(l)), RouteMatch.length(l), accuracy: 5)
    }
}
