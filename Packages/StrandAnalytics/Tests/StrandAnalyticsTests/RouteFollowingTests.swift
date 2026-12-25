import XCTest
@testable import StrandAnalytics

final class RouteFollowingTests: XCTestCase {
    private let o = RouteFollowing.Point(lat: 37.97, lon: 23.72)
    private func at(_ north: Double, _ east: Double) -> RouteFollowing.Point {
        .init(lat: o.lat + north / 111_195, lon: o.lon + east / (111_195 * cos(o.lat * .pi / 180)))
    }
    /// A square loop of 4 km: north, east, south, west, back to the start.
    private var loop: [RouteFollowing.Point] { [at(0, 0), at(1_000, 0), at(1_000, 1_000), at(0, 1_000), at(0, 0)] }

    func testProgressGrowsAlongTheLine() {
        var f = RouteFollowing(line: loop)
        XCTAssertNil(f.update(at(500, 3), at: 0))
        XCTAssertEqual(f.doneM, 500, accuracy: 5)
        XCTAssertNil(f.update(at(1_000, 600), at: 200))
        XCTAssertEqual(f.doneM, 1_600, accuracy: 5)
        XCTAssertEqual(f.totalM, 4_000, accuracy: 5)
    }

    func testTheStartOfALoopIsNotItsFinish() {
        var f = RouteFollowing(line: loop)
        _ = f.update(at(5, 0), at: 0)
        XCTAssertLessThan(f.doneM, 50)
    }

    func testAShortDriftIsNotOffButTenSecondsFarIs() {
        var f = RouteFollowing(line: loop)
        _ = f.update(at(100, 0), at: 0)
        XCTAssertNil(f.update(at(110, 60), at: 1))              // a GPS jump
        XCTAssertNil(f.update(at(120, 2), at: 3))               // back on, the clock resets
        XCTAssertNil(f.update(at(130, 60), at: 4))
        XCTAssertNil(f.update(at(140, 62), at: 10))
        guard case .off(let m)? = f.update(at(150, 64), at: 14) else { return XCTFail("not off after 10 s far") }
        XCTAssertEqual(m, 64, accuracy: 1)
        XCTAssertTrue(f.isOff)
    }

    func testBackAfterFiveSecondsNear() {
        var f = RouteFollowing(line: loop)
        _ = f.update(at(100, 60), at: 0)
        _ = f.update(at(100, 60), at: 10)
        XCTAssertTrue(f.isOff)
        XCTAssertNil(f.update(at(200, 10), at: 20))
        XCTAssertEqual(f.update(at(210, 10), at: 25), .back)
        XCTAssertFalse(f.isOff)
    }

    func testRejoinIsAheadNotBehind() {
        var f = RouteFollowing(line: loop)
        _ = f.update(at(600, 0), at: 0)
        // Standing beside the start, but the start is behind: head for the route ahead instead.
        let r = f.rejoin(from: at(100, 50))
        XCTAssertGreaterThanOrEqual(RouteMatch.meters(o, r), 590)
    }

    func testANewWayKeepsWhatWasDone() {
        var f = RouteFollowing(line: loop)
        _ = f.update(at(1_000, 500), at: 0)
        f.replaceRemaining(with: [at(1_100, 500), at(1_100, 1_000), at(0, 1_000), at(0, 0)])
        XCTAssertEqual(f.doneM, 1_500, accuracy: 5)
        XCTAssertEqual(f.totalM, 1_500 + 500 + 1_100 + 1_000, accuracy: 10)
    }
}
