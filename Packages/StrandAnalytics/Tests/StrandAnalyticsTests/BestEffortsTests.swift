import XCTest
@testable import StrandAnalytics

/// Pins BestEfforts on synthetic tracks whose answers are known: a steady run, a run with one fast
/// kilometre inside it, a GPS jump that must not make a record, and the sport families.
final class BestEffortsTests: XCTestCase {

    /// A straight track north from the equator, one fix per second at `speeds[i]` m/s for each second.
    private func track(speeds: [Double]) -> [BestEfforts.Fix] {
        let metersPerDegree = 6_371_000.0 * .pi / 180
        var lat = 0.0, out = [BestEfforts.Fix(t: 0, lat: 0, lon: 0)]
        for (i, v) in speeds.enumerated() {
            lat += v / metersPerDegree
            out.append(BestEfforts.Fix(t: Double(i + 1), lat: lat, lon: 0))
        }
        return out
    }

    func testSteadyRunGivesProportionalTimes() {
        // 3.333 m/s = 5:00 /km, for 5.2 km.
        let fixes = track(speeds: Array(repeating: 10.0 / 3, count: 1_560))
        let efforts = BestEfforts.efforts(fixes, family: .run)
        let byName = Dictionary(uniqueKeysWithValues: efforts.map { ($0.distance.name, $0.seconds) })
        XCTAssertEqual(byName["1 km"]!, 300, accuracy: 1)
        XCTAssertEqual(byName["5 km"]!, 1_500, accuracy: 2)
        XCTAssertNil(byName["10 km"], "a 5.2 km run has no 10 km effort")
    }

    func testFastKilometreInsideASlowRunIsFound() {
        // 2 km at 6:00 /km, 1 km at 4:00 /km, 2 km at 6:00 /km.
        let slow = Array(repeating: 1_000.0 / 360, count: 720)
        let fast = Array(repeating: 1_000.0 / 240, count: 240)
        let fixes = track(speeds: slow + fast + slow)
        let km = BestEfforts.efforts(fixes, family: .run).first { $0.distance.name == "1 km" }!
        XCTAssertEqual(km.seconds, 240, accuracy: 1.5)
        XCTAssertEqual(km.startT, 720, accuracy: 2, "the effort starts where the fast kilometre does")
    }

    func testGpsJumpDoesNotMakeARecord() {
        // A steady 5:00 /km run with one fix thrown 2 km ahead for a second.
        var fixes = track(speeds: Array(repeating: 10.0 / 3, count: 600))
        let jump = fixes[300]
        fixes[300] = BestEfforts.Fix(t: jump.t, lat: jump.lat + 2_000 / (6_371_000.0 * .pi / 180), lon: 0)
        let km = BestEfforts.efforts(fixes, family: .run).first { $0.distance.name == "1 km" }!
        XCTAssertEqual(km.seconds, 300, accuracy: 3)
    }

    func testFamilies() {
        XCTAssertEqual(BestEfforts.Family.of(sport: "Running"), .run)
        XCTAssertEqual(BestEfforts.Family.of(sport: "Trail run"), .run)
        XCTAssertEqual(BestEfforts.Family.of(sport: "Cycling"), .ride)
        XCTAssertNil(BestEfforts.Family.of(sport: "Treadmill run"))
        XCTAssertNil(BestEfforts.Family.of(sport: "Walking"))
    }
}
