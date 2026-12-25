import XCTest
@testable import StrandAnalytics

final class PersonalSegmentsTests: XCTestCase {
    private let lat0 = 37.97, lon0 = 23.72
    private var dLat: Double { 1 / 111_195.0 }
    private var dLon: Double { 1 / (111_195.0 * cos(lat0 * .pi / 180)) }

    /// A track through metre offsets (north, east), a fix every 10 m at `speed` m/s, from `t0`.
    private func track(_ legs: [(Double, Double)], speed: Double = 3, t0: Double = 0, jitter: Double = 0) -> [PersonalSegments.Fix] {
        var out: [PersonalSegments.Fix] = []
        var t = t0
        for k in 1..<legs.count {
            let a = legs[k - 1], b = legs[k]
            let d = hypot(b.0 - a.0, b.1 - a.1), n = max(1, Int(d / 10))
            for i in 0..<n {
                let f = Double(i) / Double(n)
                out.append(.init(t: t, lat: lat0 + (a.0 + (b.0 - a.0) * f + jitter) * dLat,
                                 lon: lon0 + (a.1 + (b.1 - a.1) * f) * dLon, alt: a.0 + (b.0 - a.0) * f))
                t += d / Double(n) / speed
            }
        }
        let last = legs[legs.count - 1]
        out.append(.init(t: t, lat: lat0 + (last.0 + jitter) * dLat, lon: lon0 + last.1 * dLon, alt: last.0))
        return out
    }

    /// Three different runs that all use the same 1 km straight north (0,0) → (1000,0).
    private var runs: [[PersonalSegments.Fix]] {
        [track([(-600, -800), (0, 0), (1_000, 0), (1_500, 900)], speed: 3.0),
         track([(-500, 900), (0, 0), (1_000, 0), (1_700, -700)], speed: 3.3, jitter: 8),
         track([(0, -1_200), (0, 0), (1_000, 0), (1_000, 1_200)], speed: 2.8, jitter: -10)]
    }

    func testFindsTheSharedStretchAndNothingElse() throws {
        let segs = PersonalSegments.find(runs)
        XCTAssertEqual(segs.count, 1)
        let s = try XCTUnwrap(segs.first)
        XCTAssertEqual(s.meters, 1_000, accuracy: 120)
        XCTAssertGreaterThan(try XCTUnwrap(s.grade), 0.5)          // heights rise 1 m per metre north in the fixture
    }

    func testTimesEachPassAtItsOwnSpeed() throws {
        let seg = try XCTUnwrap(PersonalSegments.find(runs).first)
        let fast = try XCTUnwrap(PersonalSegments.time(runs[1], on: seg))
        let slow = try XCTUnwrap(PersonalSegments.time(runs[2], on: seg))
        XCTAssertLessThan(fast, slow)
        XCTAssertEqual(fast, seg.meters / 3.3, accuracy: 30)
    }

    func testTheWrongWayOrALeftTurnHalfwayIsNotTimed() throws {
        let seg = try XCTUnwrap(PersonalSegments.find(runs).first)
        XCTAssertNil(PersonalSegments.time(track([(1_000, 0), (0, 0)]), on: seg))
        XCTAssertNil(PersonalSegments.time(track([(0, 0), (500, 0), (500, 800)]), on: seg))
    }

    func testTwoPassesKeepTheFaster() throws {
        let seg = try XCTUnwrap(PersonalSegments.find(runs).first)
        let lap = track([(0, 0), (1_000, 0)], speed: 2.5) + track([(1_000, 0), (1_000, 300), (0, 300), (0, 0)], speed: 3, t0: 400)
            + track([(0, 0), (1_000, 0)], speed: 4, t0: 1_400)
        XCTAssertEqual(try XCTUnwrap(PersonalSegments.time(lap, on: seg)), seg.meters / 4, accuracy: 30)
    }

    func testTwoRunsAreNotEnough() {
        XCTAssertTrue(PersonalSegments.find(Array(runs.prefix(2))).isEmpty)
    }
}
