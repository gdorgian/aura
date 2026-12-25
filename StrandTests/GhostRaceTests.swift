import XCTest
import StrandAnalytics
@testable import NOOP_Staging

final class GhostRaceTests: XCTestCase {
    /// About 1 km due east from Syntagma, a point every ~10 m.
    private let line: [RouteFollowing.Point] = (0...100).map { .init(lat: 37.9755, lon: 23.7348 + Double($0) * 0.0001137) }

    /// The earlier run: steady along the line at `secondsPerPoint`, one fix per line point.
    private func run(secondsPerPoint: Double, upTo last: Int = 100) -> [(lat: Double, lon: Double, tMs: Int64)] {
        (0...last).map { (line[$0].lat, line[$0].lon, Int64(Double($0) * secondsPerPoint * 1000)) }
    }

    func testGhostIsWhereTheEarlierRunWasAtTheSameMoment() throws {
        let ghost = try XCTUnwrap(GhostRace.make(line: line, points: run(secondsPerPoint: 2)))
        let total = try XCTUnwrap(ghost.marks.last?.m)
        XCTAssertEqual(total, 1_000, accuracy: 15)
        XCTAssertEqual(ghost.metres(at: 100), total / 2, accuracy: 15)
        XCTAssertEqual(try XCTUnwrap(ghost.seconds(toReach: total / 2)), 100, accuracy: 3)
    }

    func testLeadIsSecondsAheadOrBehind() throws {
        let ghost = try XCTUnwrap(GhostRace.make(line: line, points: run(secondsPerPoint: 2)))
        let half = try XCTUnwrap(ghost.marks.last?.m) / 2
        XCTAssertEqual(try XCTUnwrap(ghost.lead(doneM: half, elapsed: 90)), 10, accuracy: 3)   // got there 10 s sooner
        XCTAssertEqual(try XCTUnwrap(ghost.lead(doneM: half, elapsed: 115)), -15, accuracy: 3)
    }

    func testARunThatStoppedShortIsNoGhost() {
        XCTAssertNil(GhostRace.make(line: line, points: run(secondsPerPoint: 2, upTo: 50)))
    }

    func testARunTheOtherWayIsNoGhost() {
        let back = run(secondsPerPoint: 2).enumerated().map { i, p in (line[100 - i].lat, line[100 - i].lon, p.tMs) }
        XCTAssertNil(GhostRace.make(line: line, points: back))
    }

    func testLeadChangesOnlyPastTheMarginAndAfterTheStart() {
        var lead = GhostRace.Lead()
        XCTAssertNil(lead.update(lead: 5, doneM: 20))      // first side is set, no buzz
        XCTAssertNil(lead.update(lead: -5, doneM: 50))     // too early in the run to call
        XCTAssertNil(lead.update(lead: -2, doneM: 300))    // inside the margin
        XCTAssertEqual(lead.update(lead: 4, doneM: 300), true)
        XCTAssertNil(lead.update(lead: 1, doneM: 320))
        XCTAssertEqual(lead.update(lead: -3.5, doneM: 340), false)
    }
}
