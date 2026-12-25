import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The moving wake after an alarm survives the time merge; the quiet stretch after it is read again
/// (audit 2026-12-19).
final class SleepReplayAlarmTests: XCTestCase {

    func testTheMovingHalfStaysAwakeAndTheQuietHalfIsReadAgain() {
        let n = SleepReplay.night()
        let ring = n.end - 3600, back = ring + 1800
        let motion = (n.start..<n.end).map { time in
            GravitySample(ts: time, x: 0, y: 0, z: 1, dynAccel: (ring..<back).contains(time) ? 0.020 : 0.005)
        }
        let raw: [StageSegment] = [.init(start: n.start, end: back, stage: "light"), .init(start: back, end: n.end, stage: "wake")]
        let marked = AlarmWake.apply(raw, start: n.start, end: n.end, grav: motion, rings: [ring])
        XCTAssertEqual(SleepReplay.wake(marked), 3600, "the alarm pass adds only the moving half")
        let span = AlarmWake.wakeSpan(marked, start: n.start, end: n.end, grav: motion, rings: [ring])
        XCTAssertEqual(span?.start, ring)
        XCTAssertEqual(span?.end, back)
        let session = SleepSession(start: n.start, end: n.end, efficiency: 0.875, stages: marked, restingHR: 50, avgHRV: 40)
        let final = NightTimesMix.apply(session, hr: n.hr, rr: [], gravity: motion, band: n.band, steps: [],
                                        skinTemp: [], family: .whoop5, phone: [], alarmRings: [ring])
        XCTAssertEqual(SleepReplay.wake(final.stages.filter { $0.start >= ring && $0.end <= back }), 1800,
                       "the moving half stays awake")
        XCTAssertEqual(SleepReplay.wake(final.stages.filter { $0.start >= back }), 0,
                       "the night model reads the quiet half asleep")
    }
}
