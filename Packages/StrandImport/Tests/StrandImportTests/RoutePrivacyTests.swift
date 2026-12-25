import XCTest
@testable import StrandImport

final class RoutePrivacyTests: XCTestCase {
    /// A 2 km straight line north, a point every 10 m.
    private let lats = (0...200).map { 52.5 + Double($0) * 10 / 111_195 }
    private var lons: [Double] { Array(repeating: 13.4, count: lats.count) }

    func testStartAndFinishCirclesAreHidden() {
        // 405 m, so no point sits on the line: the first shown is 410 m out, the last 410 m before the end.
        let keep = RoutePrivacy.visible(lats: lats, lons: lons, endsRadiusM: 405, places: [])
        XCTAssertEqual(keep.firstIndex(of: true), 41)
        XCTAssertEqual(keep.lastIndex(of: true), 159)
        XCTAssertEqual(keep.filter { $0 }.count, 119)
    }

    func testALoopHomeHidesItsReturnInsideTheStartCircle() {
        // Out 1 km north and back: the return leg's last 400 m sits inside both circles.
        let out = Array(lats.prefix(101)), back = Array(out.reversed().dropFirst())
        let loop = out + back
        let keep = RoutePrivacy.visible(lats: loop, lons: Array(repeating: 13.4, count: loop.count),
                                        endsRadiusM: 405, places: [])
        XCTAssertEqual(keep.filter { $0 }.count, 59 * 2 + 1)   // 410 m…1 km out, and back again
    }

    func testOffKeepsEverything() {
        XCTAssertTrue(RoutePrivacy.visible(lats: lats, lons: lons, endsRadiusM: 0, places: []).allSatisfy { $0 })
    }

    func testHideAllHidesEverything() {
        XCTAssertFalse(RoutePrivacy.visible(lats: lats, lons: lons, endsRadiusM: 0, places: [], hideAll: true).contains(true))
    }

    func testAPlaceHidesItsCircleWhereverItFalls() {
        // A 150 m circle around the route's middle (1 km in).
        let home = RoutePrivacy.Place(name: "Home", lat: lats[100], lon: 13.4, radiusM: 150)
        let keep = RoutePrivacy.visible(lats: lats, lons: lons, endsRadiusM: 0, places: [home])
        XCTAssertFalse(keep[100])
        XCTAssertFalse(keep[86])
        XCTAssertTrue(keep[84])
        XCTAssertTrue(keep[0])
        XCTAssertEqual(keep.filter { !$0 }.count, 31)        // 85...115
    }

    func testOneSessionsRuleOnlyHidesMore() {
        func rule(_ ends: Double, _ all: Bool, _ session: RoutePrivacy.SessionRule?) -> [Double] {
            let r = RoutePrivacy.tightened(hideEndsM: ends, hideAll: all, by: session, endsM: 400)
            return [r.hideEndsM, r.hideAll ? 1 : 0]
        }
        XCTAssertEqual(rule(0, false, nil), [0, 0])
        XCTAssertEqual(rule(0, false, .ends), [400, 0])
        XCTAssertEqual(rule(600, false, .ends), [600, 0], "the wearer's own distance stays")
        XCTAssertEqual(rule(0, false, .map), [0, 1])
        XCTAssertEqual(rule(400, true, nil), [400, 1])
        XCTAssertEqual(rule(400, true, .ends), [400, 1], "hidden for every session stays hidden")
    }

    func testVariationIsStablePerSessionAndStaysInRange() {
        XCTAssertEqual(RoutePrivacy.varied(400, seed: 1_761_600_000), RoutePrivacy.varied(400, seed: 1_761_600_000))
        let values = (0..<500).map { RoutePrivacy.varied(400, seed: 1_761_600_000 + $0 * 3_601) }
        XCTAssertTrue(values.allSatisfy { $0 >= 320 && $0 <= 480 })
        // Spread across the range, not stuck near the setting.
        XCTAssertLessThan(values.min()!, 335)
        XCTAssertGreaterThan(values.max()!, 465)
    }

    func testFilterKeepsTimesAndAltitude() {
        let route = lats.indices.map { TCXExporter.RouteSample(ts: 1000 + $0, lat: lats[$0], lon: 13.4, altM: Double($0)) }
        let kept = RoutePrivacy.filter(route, endsRadiusM: 405, places: [])
        XCTAssertEqual(kept.first?.ts, 1041)
        XCTAssertEqual(kept.first?.altM, 41)
        XCTAssertEqual(kept.count, 119)
    }

    func testEmptyRoute() {
        XCTAssertEqual(RoutePrivacy.visible(lats: [], lons: [], endsRadiusM: 400, places: []), [])
    }
}
