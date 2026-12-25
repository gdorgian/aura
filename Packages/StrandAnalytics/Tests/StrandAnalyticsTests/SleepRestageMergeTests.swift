import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// The re-stage after an edit or a sync runs the nightly scan's time merge, so what the merge marks awake is not
/// lost when a night is re-staged (20 Dec 2026).
final class SleepRestageMergeTests: XCTestCase {

    private func restage(_ n: SleepReplay.Night, hr: [HRSample]? = nil, grav: [GravitySample]? = nil,
                         phone: [(start: Int, end: Int)] = [], long: [(start: Int, end: Int)] = [],
                         rings: [Int] = []) -> [StageSegment] {
        AnalyticsEngine.restageWindow(start: n.start, end: n.end, grav: grav ?? n.grav, hr: hr ?? n.hr, rr: [],
                                      resp: [], steps: [], skinTemp: [], band: n.band, alarmRings: rings,
                                      phone: phone, phoneLong: long, useV2: true, useMotionAwareWake: false)
    }

    private func wake(_ stages: [StageSegment], from a: Int, to b: Int) -> Int {
        SleepReplay.wake(stages.compactMap { s in
            let x = max(s.start, a), y = min(s.end, b)
            return y > x ? StageSegment(start: x, end: y, stage: s.stage) : nil
        })
    }

    /// Scrolling in bed for 30 min: a still wrist and a sleeping pulse, so only the phone says awake.
    func testLongPhoneUseIsAwakeAfterARestage() {
        let n = SleepReplay.night()
        let use = (start: n.mid, end: n.mid + 1800)
        let stages = restage(n, phone: [(start: use.start, end: use.start + 600)], long: [use])
        XCTAssertGreaterThanOrEqual(wake(stages, from: use.start, to: use.end), 600, "the unlock's first 10 min are wake")
    }

    /// An unlock of 600 s and one of 601 s differ by at most that second after a re-stage, and both read awake.
    func testOneSecondMoreUnlockedAddsAtMostThatSecondAfterARestage() {
        let n = SleepReplay.night()
        let wake = [600, 601].map { seconds in
            self.wake(restage(n, phone: [(start: n.mid, end: n.mid + 600)], long: [(start: n.mid, end: n.mid + seconds)]),
                      from: n.mid, to: n.mid + seconds)
        }
        XCTAssertGreaterThanOrEqual(wake[0], 600)
        XCTAssertLessThanOrEqual(abs(wake[1] - wake[0]), 1)
    }

    /// A rising pulse with the phone unlocked for 8 min: the night model's awakening.
    func testTheNightModelsAwakeningIsKeptAfterARestage() {
        let n = SleepReplay.night()
        let seconds = 480
        let beat = n.hr.map { HRSample(ts: $0.ts, bpm: $0.bpm + ((n.mid..<n.mid + seconds).contains($0.ts) ? 15 : 0)) }
        let stages = restage(n, hr: beat, phone: [(start: n.mid, end: n.mid + seconds)])
        XCTAssertGreaterThan(wake(stages, from: n.mid - 120, to: n.mid + seconds + 120), 0)
    }

    /// The alarm's moving wake reaches the merge on a re-stage and stays awake; the quiet stretch after it is
    /// read again (as `SleepReplayAlarmTests` on the nightly path).
    func testTheAlarmsMovingWakeIsKeptAfterARestage() {
        let n = SleepReplay.night()
        let ring = n.end - 3600, back = ring + 1800
        let motion = (n.start..<n.end).map { time in
            GravitySample(ts: time, x: 0, y: 0, z: 1, dynAccel: (ring..<back).contains(time) ? 0.020 : 0.005)
        }
        let raw: [StageSegment] = [.init(start: n.start, end: back, stage: "light"), .init(start: back, end: n.end, stage: "wake")]
        let marked = AlarmWake.apply(raw, start: n.start, end: n.end, grav: motion, rings: [ring])
        let stages = NightTimesMix.restaged(marked, start: n.start, end: n.end, hr: n.hr, rr: [], gravity: motion,
                                            band: n.band, steps: [], skinTemp: [], phone: [], phoneLong: [],
                                            alarmRings: [ring])
        XCTAssertEqual(wake(stages, from: ring, to: back), 1800, "the moving half stays awake")
        XCTAssertEqual(wake(stages, from: back, to: n.end), 0, "the night model reads the quiet half asleep")
    }

    /// The window is the wearer's: the merge never moves its start or end.
    func testTheWindowDoesNotMove() {
        let n = SleepReplay.night()
        let stages = restage(n, long: [(start: n.mid, end: n.mid + 1800)])
        XCTAssertEqual(stages.map(\.start).min(), n.start)
        XCTAssertEqual(stages.map(\.end).max(), n.end)
    }
}

/// A later wake-time edit adds the sleep: the re-stage keeps the window's own waking and does not score the
/// minutes after the night model's waking as awake (review 20 Dec 2026).
final class SleepRestageLaterWakeTests: XCTestCase {

    func testALaterWakeEditAddsSleep() {
        let n = SleepReplay.night()
        let edited = n.end + 5400
        // The wearer says asleep to `edited`; from `n.end` the strap's state and the pulse read awake, so the night
        // model wakes there.
        let grav = (n.start - 7200..<edited + 10800).map {
            GravitySample(ts: $0, x: 0, y: 0, z: 1, dynAccel: $0 < n.start || $0 >= edited ? 0.05 : 0.005)
        }
        let hr = stride(from: n.start - 7200, to: edited + 10800, by: 10).map {
            HRSample(ts: $0, bpm: $0 < n.start || $0 >= n.end ? 85 : 50)
        }
        let stages = NightTimesMix.restaged([StageSegment(start: n.start, end: edited, stage: "light")],
                                            start: n.start, end: edited, hr: hr, rr: [], gravity: grav,
                                            band: n.band, steps: [], skinTemp: [], phone: [], phoneLong: [])
        let asleep = stages.filter { !SleepStageVocabulary.isWake($0.stage) }.reduce(0) { $0 + $1.end - $1.start }
        XCTAssertEqual(asleep, edited - n.start, "the 90 minutes the edit added are sleep")
    }
}
