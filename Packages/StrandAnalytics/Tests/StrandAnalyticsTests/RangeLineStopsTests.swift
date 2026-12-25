import XCTest
@testable import StrandAnalytics

final class RangeLineStopsTests: XCTestCase {
    private typealias Stop = RangeLineStops.Stop
    /// Poor, fair, good.
    private let zones: [Range<Double>] = [0..<30, 30..<60, 60..<100]

    private func stops(_ values: [Double], zones: [Range<Double>]? = nil) -> [Stop] {
        RangeLineStops.stops(points: values.enumerated().map { (x: Double($0.offset), value: $0.element) },
                             zones: zones ?? self.zones, domain: 0...Double(max(1, values.count - 1)))
    }

    func testEachReadingTakesTheRangeItFallsIn() {
        XCTAssertEqual(stops([10, 40, 80]), [Stop(location: 0, zone: 0), Stop(location: 0.5, zone: 1), Stop(location: 1, zone: 2)])
    }

    func testTheColourFollowsTheRangeNotTheHeight() {
        // The same line falling: the low value keeps the low range's own index, whatever that range means.
        XCTAssertEqual(stops([80, 40, 10]).map(\.zone), [2, 1, 0])
    }

    func testAnEdgeBelongsToTheRangeItOpens() {
        XCTAssertEqual(stops([29.9, 30]).map(\.zone), [0, 1])
    }

    func testAJumpPassesThroughTheRangeBetween() {
        // 0 to 90: fair's middle, 45, is half way there, and the same falling.
        XCTAssertEqual(stops([0, 90]), [Stop(location: 0, zone: 0), Stop(location: 0.5, zone: 1), Stop(location: 1, zone: 2)])
        XCTAssertEqual(stops([90, 0]), [Stop(location: 0, zone: 2), Stop(location: 0.5, zone: 1), Stop(location: 1, zone: 0)])
    }

    func testAJumpOverSeveralRangesKeepsTheirOrder() {
        let five: [Range<Double>] = [0..<20, 20..<40, 40..<60, 60..<80, 80..<100]
        for run in [stops([5, 95], zones: five), stops([95, 5], zones: five)] {
            XCTAssertEqual(run.count, 5)
            XCTAssertEqual(run.map(\.location), run.map(\.location).sorted())
        }
        XCTAssertEqual(stops([95, 5], zones: five).map(\.zone), [4, 3, 2, 1, 0])
    }

    func testEveryValueInOneRangeKeepsOnlyTheEnds() {
        XCTAssertEqual(stops([70, 75, 80, 90, 65]), [Stop(location: 0, zone: 2), Stop(location: 1, zone: 2)])
    }

    func testOnePointAndNone() {
        XCTAssertEqual(stops([45]), [Stop(location: 0, zone: 1)])
        XCTAssertEqual(stops([]), [])
    }

    func testGapsKeepEachReadingAtItsOwnPlace() {
        let run = RangeLineStops.stops(points: [(x: 10, value: 10), (x: 12, value: 40), (x: 90, value: 45), (x: 100, value: 70)],
                                       zones: zones, domain: 0...100)
        XCTAssertEqual(run, [Stop(location: 0.1, zone: 0), Stop(location: 0.12, zone: 1),
                             Stop(location: 0.9, zone: 1), Stop(location: 1, zone: 2)])
    }

    func testOpenEndedRangesOutsideValuesAndNoRanges() {
        // A lab's range runs to a billion either side; a labelled table can leave a hole.
        XCTAssertEqual(stops([5, 50], zones: [-1e9..<20, 20..<1e9]).map(\.zone), [0, 1])
        XCTAssertEqual(stops([5, 25, 50], zones: [0..<20, 30..<60]).map(\.zone), [0, nil, 1])
        XCTAssertEqual(stops([.nan, 50]).map(\.zone), [1])
        XCTAssertEqual(stops([1, 2], zones: []), [])
        XCTAssertEqual(RangeLineStops.stops(points: [(x: 1, value: 1)], zones: zones, domain: 5...5), [])
    }
}
