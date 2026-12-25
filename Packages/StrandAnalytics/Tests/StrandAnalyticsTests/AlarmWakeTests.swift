import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// After an alarm the wearer heard, lying awake with a near-still wrist (scrolling, dozing through the ring)
/// is wake until the wrist settles (`AlarmWake`).
final class AlarmWakeTests: XCTestCase {

    let t0 = 1_760_000_000 / 600 * 600
    let hours6 = 6 * 3600

    /// One sample a second. Asleep: p90 about 0.007 g. Awake in bed: p90 about 0.018 g.
    func grav(awake: (Int) -> Bool) -> [GravitySample] {
        (0..<hours6).map { s in
            let g = awake(s) ? 0.012 + (s % 5 == 0 ? 0.006 : 0) : 0.006 + (s % 3 == 0 ? 0.001 : 0)
            return GravitySample(ts: t0 + s, x: 0, y: 0, z: 1, dynAccel: g)
        }
    }

    var lightNight: [StageSegment] { [StageSegment(start: t0, end: t0 + hours6, stage: "light")] }

    /// Ring at 5 h, scrolling for 40 min, then asleep again.
    func testAwakeAfterTheRingUntilTheWristSettles() {
        let ring = t0 + 5 * 3600
        let back = ring + 40 * 60
        let g = grav { s in t0 + s >= ring && t0 + s < back }
        let out = AlarmWake.apply(lightNight, start: t0, end: t0 + hours6, grav: g, rings: [ring])
        XCTAssertEqual(out, [
            StageSegment(start: t0, end: ring, stage: "light"),
            StageSegment(start: ring, end: back, stage: "wake"),
            StageSegment(start: back, end: t0 + hours6, stage: "light"),
        ])
    }

    /// A wrist that never settles before the night's end leaves the night unchanged.
    func testNeverSettlesNoChange() {
        let ring = t0 + 5 * 3600
        let g = grav { s in t0 + s >= ring }
        XCTAssertEqual(AlarmWake.apply(lightNight, start: t0, end: t0 + hours6, grav: g, rings: [ring]), lightNight)
    }

    func testStillAfterTheRingAsleepAgainAtOnce() {
        let ring = t0 + 5 * 3600
        let g = grav { _ in false }
        XCTAssertEqual(AlarmWake.apply(lightNight, start: t0, end: t0 + hours6, grav: g, rings: [ring]), lightNight)
    }

    func testNoRingNoChange() {
        let g = grav { s in s >= 5 * 3600 }
        XCTAssertEqual(AlarmWake.apply(lightNight, start: t0, end: t0 + hours6, grav: g, rings: []), lightNight)
        // A ring outside the night does not count.
        XCTAssertEqual(AlarmWake.apply(lightNight, start: t0, end: t0 + hours6, grav: g, rings: [t0 + hours6 + 60]),
                       lightNight)
    }

    func testTooLittleSleepBeforeTheRingNoChange() {
        let ring = t0 + 20 * 60
        let g = grav { s in t0 + s >= ring }
        XCTAssertEqual(AlarmWake.apply(lightNight, start: t0, end: t0 + hours6, grav: g, rings: [ring]), lightNight)
    }

    func testOnlySleepTurnsIntoWake() {
        let ring = t0 + 5 * 3600
        let stages = [
            StageSegment(start: t0, end: ring + 600, stage: "deep"),
            StageSegment(start: ring + 600, end: ring + 900, stage: "wake"),
            StageSegment(start: ring + 900, end: t0 + hours6, stage: "rem"),
        ]
        let back = ring + 40 * 60
        let g = grav { s in t0 + s >= ring && t0 + s < back }
        let out = AlarmWake.apply(stages, start: t0, end: t0 + hours6, grav: g, rings: [ring])
        XCTAssertEqual(out, [
            StageSegment(start: t0, end: ring, stage: "deep"),
            StageSegment(start: ring, end: back, stage: "wake"),
            StageSegment(start: back, end: t0 + hours6, stage: "rem"),
        ])
    }

    /// The strap often still says "asleep" while the wearer scrolls; its wake veto must not undo the rule.
    func testStrapAsleepVetoDoesNotUndoIt() {
        let ring = t0 + 5 * 3600
        let back = ring + 40 * 60
        let g = grav { s in t0 + s >= ring && t0 + s < back }
        let band = stride(from: t0, to: t0 + hours6, by: 30).map { (ts: $0, state: 2) }
        let out = SleepStager.applyStrapEvidence(lightNight, start: t0, end: t0 + hours6, hr: [], grav: g,
                                                 bandSleepState: band, alarmRings: [ring])
        XCTAssertTrue(out.contains(StageSegment(start: ring, end: back, stage: "wake")), "\(out)")
    }
}
