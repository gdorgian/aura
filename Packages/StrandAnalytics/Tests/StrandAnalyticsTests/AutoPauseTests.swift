import XCTest
@testable import StrandAnalytics

final class AutoPauseTests: XCTestCase {
    /// Feed one speed per second from `start`; return each event with its second.
    private func run(_ a: inout AutoPause, _ speeds: [Double], from start: Double = 0) -> [(Double, AutoPause.Event)] {
        speeds.enumerated().compactMap { i, v in a.speed(v, at: start + Double(i)).map { (start + Double(i), $0) } }
    }

    func testARunnerStoppingAtALightPausesAfterSixSecondsAndResumesAfterTwo() {
        var a = AutoPause(mode: .foot)
        let speeds = Array(repeating: 3.0, count: 10) + Array(repeating: 0.2, count: 20) + Array(repeating: 3.0, count: 5)
        let events = run(&a, speeds)
        XCTAssertEqual(events.map(\.1), [.pause, .resume])
        XCTAssertEqual(events[0].0, 16)      // slow from 10, six seconds on
        XCTAssertEqual(events[1].0, 32)      // fast from 30, two seconds on
    }

    func testASlowCornerOrOneBadFixDoesNotPause() {
        var a = AutoPause(mode: .ride)
        let speeds: [Double] = [6, 6, 0.4, 0.4, 0.4, 6, 6, 0.2, 6, 6]
        XCTAssertTrue(run(&a, speeds).isEmpty)
    }

    func testRideUsesItsOwnThresholds() {
        var a = AutoPause(mode: .ride)
        // 0.8 m/s is a stop on a bike (under 1.0) but would be walking pace on foot (over 0.5).
        XCTAssertEqual(run(&a, Array(repeating: 0.8, count: 6)).map(\.1), [.pause])
        var f = AutoPause(mode: .foot)
        XCTAssertTrue(run(&f, Array(repeating: 0.8, count: 10)).isEmpty)
    }

    func testNoFixesForAWhileIsAStop() {
        var a = AutoPause(mode: .foot)
        _ = run(&a, Array(repeating: 3.0, count: 5))       // last fix at 4
        XCTAssertNil(a.tick(at: 9))
        XCTAssertEqual(a.tick(at: 10), .pause)
        XCTAssertNil(a.tick(at: 20))                       // already paused
        XCTAssertEqual(run(&a, [3, 3, 3], from: 30).map(\.1), [.resume])
    }

    func testNoTickPauseBeforeTheFirstFix() {
        var a = AutoPause(mode: .ride)
        XCTAssertNil(a.tick(at: 100))
    }

    func testUnknownSpeedIsIgnored() {
        var a = AutoPause(mode: .foot)
        XCTAssertTrue(run(&a, Array(repeating: -1, count: 20)).isEmpty)
    }

    func testPedometerResumesAtOnceAndHalvesTheStopWait() {
        var a = AutoPause(mode: .foot)
        _ = a.pedometer(moving: false, at: 0)
        XCTAssertEqual(run(&a, Array(repeating: 0.2, count: 5)).map(\.0), [3])   // 3 s instead of 6
        XCTAssertEqual(a.pedometer(moving: true, at: 10), .resume)
        XCTAssertFalse(a.paused)
    }
}
