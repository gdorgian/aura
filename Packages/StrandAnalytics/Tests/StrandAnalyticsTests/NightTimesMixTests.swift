import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class NightTimesMixTests: XCTestCase {

    let t0 = 1_794_000_000 / 30 * 30

    /// In bed at t0, asleep an hour later, an awakening and deep and REM inside, woke at 8h20, up at 10h.
    func night() -> SleepSession {
        let stages = [
            StageSegment(start: t0, end: t0 + 3_600, stage: "wake"),
            StageSegment(start: t0 + 3_600, end: t0 + 7_200, stage: "light"),
            StageSegment(start: t0 + 7_200, end: t0 + 10_800, stage: "deep"),
            StageSegment(start: t0 + 10_800, end: t0 + 11_400, stage: "wake"),
            StageSegment(start: t0 + 11_400, end: t0 + 21_600, stage: "rem"),
            StageSegment(start: t0 + 21_600, end: t0 + 30_000, stage: "light"),
            StageSegment(start: t0 + 30_000, end: t0 + 36_000, stage: "wake"),
        ]
        return SleepSession(start: t0, end: t0 + 36_000, efficiency: 0.8, stages: stages, restingHR: 55, avgHRV: 60)
    }

    func mix(layDown: Int, onset: Int = 3_660, woke: Int) -> SleepSession {
        NightTimesMix.mixed(night(), layDown: t0 + layDown, onset: t0 + onset, woke: t0 + woke, hr: [], rr: [])
    }

    func testLaterLyingDownMovesTheStartAndKeepsFallingAsleep() {
        let m = mix(layDown: 3_000, woke: 30_000)
        XCTAssertEqual(m.start, t0 + 3_000)
        XCTAssertEqual(m.end, t0 + 36_000)
        XCTAssertEqual(m.stages.first, StageSegment(start: t0 + 3_000, end: t0 + 3_600, stage: "wake"))
        XCTAssertEqual(m.stages[1], StageSegment(start: t0 + 3_600, end: t0 + 7_200, stage: "light"))
        XCTAssertEqual(Array(m.stages.dropFirst()), Array(night().stages.dropFirst()))
    }

    func testEarlierLyingDownAddsWakeBeforeTheSession() {
        let m = mix(layDown: -600, woke: 30_000)
        XCTAssertEqual(m.start, t0 - 600)
        XCTAssertEqual(m.stages.first, StageSegment(start: t0 - 600, end: t0 + 3_600, stage: "wake"))
    }

    func testLyingDownAfterFallingAsleepStopsAtFallingAsleep() {
        let m = mix(layDown: 5_000, woke: 30_000)
        XCTAssertEqual(m.start, t0 + 3_600)
        XCTAssertEqual(m.stages.first, StageSegment(start: t0 + 3_600, end: t0 + 7_200, stage: "light"))
    }

    func testEarlierWakingTurnsTheRestAwake() {
        let m = mix(layDown: 0, woke: 25_200)
        XCTAssertEqual(m.start, t0)
        XCTAssertEqual(m.stages.suffix(2), [
            StageSegment(start: t0 + 21_600, end: t0 + 25_200, stage: "light"),
            StageSegment(start: t0 + 25_200, end: t0 + 36_000, stage: "wake"),
        ])
        XCTAssertEqual(m.efficiency, Double(25_200 - 3_600 - 600) / 36_000, accuracy: 1e-9)
    }

    func testLaterWakingTurnsTheWakeBetweenIntoLightSleep() {
        let m = mix(layDown: 0, woke: 31_200)
        XCTAssertEqual(m.stages.suffix(2), [
            StageSegment(start: t0 + 21_600, end: t0 + 31_200, stage: "light"),
            StageSegment(start: t0 + 31_200, end: t0 + 36_000, stage: "wake"),
        ])
    }

    func testWakingAfterGettingUpStopsAtGettingUp() {
        let m = mix(layDown: 0, woke: 40_000)
        XCTAssertEqual(m.end, t0 + 36_000)
        XCTAssertEqual(m.stages.last, StageSegment(start: t0 + 21_600, end: t0 + 36_000, stage: "light"))
    }

    func testTheAwakeningAndStagesInsideStay() {
        let m = mix(layDown: 3_000, woke: 25_200)
        XCTAssertTrue(m.stages.contains(StageSegment(start: t0 + 7_200, end: t0 + 10_800, stage: "deep")))
        XCTAssertTrue(m.stages.contains(StageSegment(start: t0 + 10_800, end: t0 + 11_400, stage: "wake")))
        XCTAssertTrue(m.stages.contains(StageSegment(start: t0 + 11_400, end: t0 + 21_600, stage: "rem")))
    }

    func testStagesTileTheNightWithoutGaps() {
        for (lay, woke) in [(3_000, 25_200), (-600, 31_200), (5_000, 40_000), (1_234, 27_777)] {
            let m = mix(layDown: lay, woke: woke)
            XCTAssertEqual(m.stages.first?.start, m.start)
            XCTAssertEqual(m.stages.last?.end, m.end)
            for (a, b) in zip(m.stages, m.stages.dropFirst()) {
                XCTAssertEqual(a.end, b.start)
                XCTAssertNotEqual(a.stage, b.stage)
            }
        }
    }

    func testTimesOffTheGridAreSnappedToThirtySeconds() {
        let m = mix(layDown: 1_234, woke: 27_777)
        XCTAssertEqual(m.start, t0 + 1_230)
        XCTAssertEqual(m.stages.last?.start, t0 + 27_750)
    }

    func testADifferentSleepLeavesTheNightAlone() {
        XCTAssertEqual(mix(layDown: 20_000, onset: 21_000, woke: 30_000), night())
        XCTAssertEqual(mix(layDown: 0, onset: 40_000, woke: 50_000), night())
    }

    func testANightWithNoSleepIsLeftAlone() {
        let awake = SleepSession(start: t0, end: t0 + 36_000, efficiency: 0,
                                 stages: [StageSegment(start: t0, end: t0 + 36_000, stage: "wake")],
                                 restingHR: nil, avgHRV: nil)
        XCTAssertEqual(NightTimesMix.mixed(awake, layDown: t0, onset: t0 + 60, woke: t0 + 30_000, hr: [], rr: []), awake)
    }

    func testTheSameTimesChangeNothing() {
        XCTAssertEqual(mix(layDown: 0, woke: 30_000), night())
    }

    func testNapsAndNightsWithoutStrapStateAreLeftAlone() {
        let nap = SleepSession(start: t0, end: t0 + 3_600, efficiency: 1,
                               stages: [StageSegment(start: t0, end: t0 + 3_600, stage: "light")],
                               restingHR: nil, avgHRV: nil)
        let band = [(ts: t0 + 60, state: 2)]
        XCTAssertEqual(NightTimesMix.apply(nap, hr: [], rr: [], gravity: [], band: band, steps: [], skinTemp: [],
                                           phone: []), nap)
        XCTAssertEqual(NightTimesMix.apply(night(), hr: [], rr: [], gravity: [], band: [], steps: [], skinTemp: [],
                                           phone: []), night())
    }

    /// A WHOOP 4.0 night keeps the stager's times even with strap state inside it: the night model was measured
    /// on a 5.0, and on a 4.0 bicep night it moved the start over an earlier session (gdorgian/aura#6).
    func testAWhoop4NightIsLeftAlone() {
        // Still and asleep from an hour before the session: the night model lays the wearer down then.
        let from = t0 - 3_600
        let hr = stride(from: from, to: t0 + 36_000, by: 1).map { HRSample(ts: $0, bpm: $0 < t0 + 30_000 ? 52 : 80) }
        let grav = stride(from: from, to: t0 + 40_000, by: 1).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }
        let band = stride(from: from, to: t0 + 30_000, by: 60).map { (ts: $0, state: 2) }
        func apply(_ family: DeviceFamily) -> SleepSession {
            NightTimesMix.apply(night(), hr: hr, rr: [], gravity: grav, band: band, steps: [], skinTemp: [],
                                family: family, phone: [])
        }
        XCTAssertEqual(apply(.whoop5).start, from, "the same signals move a 5/MG night's start")
        XCTAssertEqual(apply(.whoop4), night())
    }

    /// Heart rate every 30 s through the night: 55 bpm, and 70 inside `raised` (seconds from t0).
    func hr(raised: [Range<Int>] = []) -> [HRSample] {
        stride(from: 0, to: 36_000, by: 30).map { o in HRSample(ts: t0 + o, bpm: raised.contains { $0.contains(o) } ? 70 : 55) }
    }

    /// Scrolling in bed (13 Dec 2026): the unlocked minutes the strap agrees with (pulse up) become wake; the
    /// session's start and end and every stage outside the span stay.
    func testLongPhoneUseInsideTheNightIsAwake() {
        let m = NightTimesMix.phoneWake(night(), phone: [(start: t0 + 25_000, end: t0 + 28_000)],
                                        hr: hr(raised: [25_000..<28_000]))
        XCTAssertEqual(m.start, t0)
        XCTAssertEqual(m.end, t0 + 36_000)
        XCTAssertEqual(m.stages, [
            StageSegment(start: t0, end: t0 + 3_600, stage: "wake"),
            StageSegment(start: t0 + 3_600, end: t0 + 7_200, stage: "light"),
            StageSegment(start: t0 + 7_200, end: t0 + 10_800, stage: "deep"),
            StageSegment(start: t0 + 10_800, end: t0 + 11_400, stage: "wake"),
            StageSegment(start: t0 + 11_400, end: t0 + 21_600, stage: "rem"),
            StageSegment(start: t0 + 21_600, end: t0 + 25_000, stage: "light"),
            StageSegment(start: t0 + 25_000, end: t0 + 28_000, stage: "wake"),
            StageSegment(start: t0 + 28_000, end: t0 + 30_000, stage: "light"),
            StageSegment(start: t0 + 30_000, end: t0 + 36_000, stage: "wake"),
        ])
        XCTAssertLessThan(m.efficiency, NightTimesMix.phoneWake(night(), phone: []).efficiency)
    }

    /// Without the strap agreeing, an unlock is brief evidence: only its first 10 minutes become wake.
    func testAnUnlockAloneIsBriefWake() {
        let m = NightTimesMix.phoneWake(night(), phone: [(start: t0 + 25_000, end: t0 + 28_000)], hr: hr())
        XCTAssertEqual(m.stages[5], StageSegment(start: t0 + 21_600, end: t0 + 25_000, stage: "light"))
        XCTAssertEqual(m.stages[6], StageSegment(start: t0 + 25_000, end: t0 + 25_600, stage: "wake"))
        XCTAssertEqual(m.stages[7], StageSegment(start: t0 + 25_600, end: t0 + 30_000, stage: "light"))
    }

    /// A span across stage edges and past the end is clipped to the session; nothing outside it changes, and a
    /// nap or no phone use leaves the session as it was.
    func testPhoneUseIsClippedAndNapsAreLeftAlone() {
        let m = NightTimesMix.phoneWake(night(), phone: [(start: t0 + 26_000, end: t0 + 36_500)],
                                        hr: hr(raised: [26_000..<36_000]))
        XCTAssertEqual(m.end, t0 + 36_000)
        XCTAssertEqual(m.stages.last, StageSegment(start: t0 + 26_000, end: t0 + 36_000, stage: "wake"))
        XCTAssertEqual(NightTimesMix.phoneWake(night(), phone: []), night())
        let nap = SleepSession(start: t0, end: t0 + 3_600, efficiency: 1,
                               stages: [StageSegment(start: t0, end: t0 + 3_600, stage: "light")],
                               restingHR: nil, avgHRV: nil)
        XCTAssertEqual(NightTimesMix.phoneWake(nap, phone: [(start: t0, end: t0 + 3_600)]), nap)
    }

    /// A phone left unlocked for hours with a still, sleeping strap: only the unlock
    /// moment reads awake, and a return to sleep after it stays sleep.
    func testAPhoneLeftUnlockedForHoursIsBriefWake() {
        let m = NightTimesMix.phoneWake(night(), phone: [(start: t0 + 3_600, end: t0 + 3_600 + 3 * 3_600 + 60)], hr: hr())
        XCTAssertEqual(m.stages[0], StageSegment(start: t0, end: t0 + 4_200, stage: "wake"))
        XCTAssertEqual(m.stages[1], StageSegment(start: t0 + 4_200, end: t0 + 7_200, stage: "light"))
        XCTAssertEqual(Array(m.stages.dropFirst(2)), Array(night().stages.dropFirst(2)))
    }

    /// A09.1 (audit 2026-12-19): eight hours staged asleep, an unlock of 10,800 s and one of 10,801 s. Before,
    /// the first added 180 wake minutes and the second none. One second must not move the night.
    func testOneSecondMoreUnlockedDoesNotFlipTheNight() {
        let start = t0
        let asleep = SleepSession(start: start, end: start + 8 * 3_600, efficiency: 1,
                                  stages: [StageSegment(start: start, end: start + 8 * 3_600, stage: "light")],
                                  restingHR: 55, avgHRV: 60)
        func wakeMin(_ unlockS: Int) -> Int {
            let m = NightTimesMix.phoneWake(asleep, phone: [(start: start + 3_600, end: start + 3_600 + unlockS)], hr: hr())
            return m.stages.filter { $0.stage == "wake" }.reduce(0) { $0 + $1.end - $1.start } / 60
        }
        XCTAssertEqual(wakeMin(10_800), 10)
        XCTAssertEqual(wakeMin(10_801), 10)
    }
}
