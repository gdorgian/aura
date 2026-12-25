import XCTest
@testable import StrandAnalytics

final class RoutePlanningTests: XCTestCase {
    private let start = RoutePlanning.Point(lat: 37.97, lon: 23.72)
    private func at(_ north: Double, _ east: Double) -> RoutePlanning.Point {
        .init(lat: start.lat + north / 111_195, lon: start.lon + east / (111_195 * cos(start.lat * .pi / 180)))
    }

    func testLoopStopsMakeATriangleOfTheRightSize() {
        let stops = RoutePlanning.loopStops(from: start, meters: 5_000, heading: 0)
        XCTAssertEqual(stops.count, 2)
        let perimeter = RoutePlanning.meters([start] + stops + [start])
        XCTAssertEqual(perimeter * RoutePlanning.streetFactor, 5_000, accuracy: 50)
        XCTAssertGreaterThan(stops[0].lat, start.lat)               // heading north
        XCTAssertLessThan(stops[0].lon, stops[1].lon)                // one west of the line, one east
    }

    func testRescaleMovesStopsTowardTheWantedLength() {
        let stops = RoutePlanning.loopStops(from: start, meters: 5_000, heading: 90)
        let bigger = RoutePlanning.rescale(stops, from: start, got: 4_000, want: 5_000)
        XCTAssertEqual(RoutePlanning.meters([start] + bigger + [start]) / RoutePlanning.meters([start] + stops + [start]),
                       1.25, accuracy: 0.01)
    }

    func testADeadEndSpurIsCut() {
        // Along a street, 150 m up a dead end and back, then on.
        let line = [start, at(200, 0), at(200, 150), at(201, 0), at(400, 0)]
        let trimmed = RoutePlanning.trimSpurs(line)
        XCTAssertEqual(trimmed.count, 3)
        XCTAssertEqual(RoutePlanning.meters(trimmed), 400, accuracy: 5)
    }

    func testASpurBackAlongAParallelLaneIsCut() {
        let line = [start, at(200, 0), at(200, 300), at(222, 300), at(222, 0), at(400, 0)]
        XCTAssertEqual(RoutePlanning.trimSpurs(line).count, 3)
    }

    func testABlockLoopAndAWholeOutAndBackAreKept() {
        let block = [start, at(200, 0), at(200, 120), at(320, 120), at(320, 0), at(201, 0), at(400, 0)]
        XCTAssertEqual(RoutePlanning.trimSpurs(block).count, block.count)
        let outAndBack = [start, at(1_000, 0), at(2_000, 0), at(1_000, 0), start]   // 4 km, longer than any spur
        XCTAssertEqual(RoutePlanning.trimSpurs(outAndBack).count, outAndBack.count)
    }
}
