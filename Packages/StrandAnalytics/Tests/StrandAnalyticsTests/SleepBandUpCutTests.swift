import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The strap's own "up" state closes the night (`SleepStager.bandUpCut`). Shapes follow a real WHOOP 5.0
/// morning: a 15-minute "up" while the wearer lay still in bed (pulse flat), back asleep, then the real
/// get-up (pulse +9 bpm) after which the wrist stayed still at a desk and the gravity run kept going.
final class SleepBandUpCutTests: XCTestCase {

    private func band(_ runs: [(from: Int, to: Int, state: Int)]) -> [(ts: Int, state: Int)] {
        runs.flatMap { r in (r.from..<r.to).map { (ts: $0, state: r.state) } }
    }

    private func pulse(_ runs: [(from: Int, to: Int, bpm: Int)]) -> [HRSample] {
        runs.flatMap { r in (r.from..<r.to).map { HRSample(ts: $0, bpm: r.bpm) } }
    }

    func testRealMorningCutsAtTheGetUpNotTheFalseUp() {
        let state = band([(0, 22_000, 2), (22_000, 22_900, 3), (22_900, 25_000, 2), (25_000, 26_000, 3)])
        let hr = pulse([(0, 25_000, 69), (25_000, 26_000, 77)])
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 26_000, bandSleepState: state, hr: hr), 25_000)
    }

    func testUpWithAFlatPulseIsStillInBed() {
        let state = band([(0, 22_000, 2), (22_000, 24_000, 3)])
        let hr = pulse([(0, 24_000, 69)])
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 24_000, bandSleepState: state, hr: hr))
    }

    func testFinalUpClosesTheNightAfterABathroomTrip() {
        let start = 0, end = 30_000
        let state = band([(0, 22_000, 2), (22_000, 22_900, 3), (22_900, 25_000, 2), (25_000, 30_000, 3)])
        XCTAssertEqual(SleepStager.bandUpCut(start: start, end: end, bandSleepState: state), 25_000)
    }

    func testUpFollowedBySleepDoesNotCut() {
        let state = band([(0, 10_000, 2), (10_000, 10_900, 3), (10_900, 20_000, 2)])
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 20_000, bandSleepState: state))
    }

    func testShortUpStirDoesNotCut() {
        let state = band([(0, 10_000, 2), (10_000, 10_060, 3), (10_060, 10_100, 1)])
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 10_100, bandSleepState: state))
    }

    func testNoBandStateKeepsTheGravityEnd() {
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 10_000, bandSleepState: []))
    }

    /// Strap motion per second: `share` of each ten seconds above the moving line.
    private func motion(_ from: Int, _ to: Int, share: Double) -> [GravitySample] {
        (from..<to).map { GravitySample(ts: $0, x: 0, y: 0, z: 1, dynAccel: Double($0 % 10) < share * 10 ? 0.1 : 0.01) }
    }

    func testUpOnALaptopInBedCutsByMovement() {
        // Awake in bed: the pulse rises only 3 bpm, but the wrist moves a fifth of the time.
        let state = band([(0, 22_000, 2), (22_000, 26_000, 3)])
        let hr = pulse([(0, 22_000, 72), (22_000, 26_000, 75)])
        let moving = motion(0, 22_000, share: 0) + motion(22_000, 26_000, share: 0.2)
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 26_000, bandSleepState: state, hr: hr, grav: moving), 22_000)
        // Lying still through the same "up": still in bed.
        let still = motion(0, 26_000, share: 0.05)
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 26_000, bandSleepState: state, hr: hr, grav: still))
    }

    func testAsleepAfterUpAtAWakingPulseKeepsTheCut() {
        // Up at 75, then the strap calls "asleep" at 78 while the wearer lies still with a film.
        let state = band([(0, 22_000, 2), (22_000, 26_000, 3), (26_000, 28_000, 2), (28_000, 29_000, 3)])
        let hr = pulse([(0, 22_000, 70), (22_000, 26_000, 78), (26_000, 29_000, 79)])
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 29_000, bandSleepState: state, hr: hr), 22_000)
        // Back to sleep for real: the pulse falls and the night goes on.
        let fell = pulse([(0, 22_000, 70), (22_000, 26_000, 78), (26_000, 29_000, 68)])
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 29_000,
                                           bandSleepState: band([(0, 22_000, 2), (22_000, 26_000, 3), (26_000, 29_000, 2)]),
                                           hr: fell))
    }

    /// A real 5.0 night (7 Nov): asleep, up for ten minutes at 05:08 with the pulse up, settling, then the
    /// strap's "asleep" for five and a half hours. The pulse in the first minutes back (74) sat a beat above
    /// the "up" stretch (73), and the night was cut at the bathroom trip. An hour of "asleep" reopens it.
    func testHoursOfAsleepAfterABathroomTripReopenTheNight() {
        let state = band([(0, 2_400, 2), (2_400, 3_000, 3), (3_000, 4_600, 1), (4_600, 24_400, 2)])
        let hr = pulse([(0, 2_400, 70), (2_400, 3_000, 84), (3_000, 4_600, 70), (4_600, 24_400, 74)])
        XCTAssertNil(SleepStager.bandUpCut(start: 0, end: 24_400, bandSleepState: state, hr: hr))
        // The same return lasting under an hour still keeps the cut when the pulse says awake.
        let short = band([(0, 2_400, 2), (2_400, 3_000, 3), (3_000, 4_600, 1), (4_600, 7_600, 2), (7_600, 8_000, 3)])
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 8_000, bandSleepState: short, hr: hr), 2_400)
    }

    /// A real 5.0 morning (27 Nov): alarm, bathroom, back to bed. The strap's "up" lasted 16.5 minutes, three
    /// of them walking (pulse 90) and the rest lying back in bed at a sleeping pulse (67), then "asleep" for
    /// 20.5 minutes at 68, then the real get-up. Night pulse 70. The return was refused by 1 bpm and the
    /// night ended at the bathroom trip; Fitbit on the other wrist scored the second sleep.
    func testBackToSleepAfterTheAlarmReopensAtTheNightsSleepingPulse() {
        let state = band([(0, 27_000, 2), (27_000, 27_990, 3), (27_990, 29_220, 2), (29_220, 30_000, 3)])
        let hr = pulse([(0, 27_000, 70), (27_000, 27_180, 90), (27_180, 27_990, 67),
                        (27_990, 29_220, 68), (29_220, 30_000, 80)])
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 30_000, bandSleepState: state, hr: hr), 29_220)
        // Too little sleep before the cut to know the night's pulse: the first rule alone decides.
        let short = band([(0, 2_000, 2), (2_000, 2_990, 3), (2_990, 4_220, 2), (4_220, 5_000, 3)])
        let shortHR = pulse([(0, 2_000, 70), (2_000, 2_180, 90), (2_180, 2_990, 67),
                             (2_990, 4_220, 68), (4_220, 5_000, 80)])
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 5_000, bandSleepState: short, hr: shortHR), 2_000)
    }

    func testBriefAsleepBlipAfterUpStillCuts() {
        let state = band([(0, 10_000, 2), (10_000, 11_000, 3), (11_000, 11_030, 2), (11_030, 12_000, 3)])
        XCTAssertEqual(SleepStager.bandUpCut(start: 0, end: 12_000, bandSleepState: state), 10_000)
    }

    // MARK: - "up" inside the night

    private func wakeSeconds(_ stages: [StageSegment], _ from: Int, _ to: Int) -> Int {
        stages.filter { $0.stage == "wake" }.reduce(0) { $0 + max(0, min($1.end, to) - max($1.start, from)) }
    }

    /// A real 5.0 night: walking from 07:12 (t=4_200), the strap's "up" from 07:22 (t=4_800) for 30 minutes,
    /// the wrist settled at 07:44 (t=6_100), asleep again. The stager had staged it all as sleep.
    func testBathroomTripInsideTheNightIsAwake() {
        let state = band([(0, 4_800, 2), (4_800, 6_600, 3), (6_600, 12_000, 2)])
        let hr = pulse([(0, 4_200, 64), (4_200, 5_100, 70), (5_100, 12_000, 66)])
        let grav = motion(0, 4_200, share: 0) + motion(4_200, 6_100, share: 0.2) + motion(6_100, 12_000, share: 0)
        let asleep = [StageSegment(start: 0, end: 12_000, stage: "light")]
        let out = SleepStager.applyBandUpWake(asleep, start: 0, end: 12_000, bandSleepState: state, hr: hr, grav: grav)
        XCTAssertGreaterThanOrEqual(wakeSeconds(out, 4_200, 6_100), 1_800)   // out of bed until settled
        XCTAssertEqual(wakeSeconds(out, 0, 4_100), 0)
        XCTAssertEqual(wakeSeconds(out, 6_500, 12_000), 0)
    }

    /// The strap's false "up" lying still in bed, pulse flat: stays asleep.
    func testStillFalseUpInsideTheNightStaysAsleep() {
        let state = band([(0, 4_800, 2), (4_800, 5_700, 3), (5_700, 12_000, 2)])
        let hr = pulse([(0, 12_000, 66)])
        let grav = motion(0, 12_000, share: 0)
        let asleep = [StageSegment(start: 0, end: 12_000, stage: "light")]
        XCTAssertEqual(SleepStager.applyBandUpWake(asleep, start: 0, end: 12_000, bandSleepState: state, hr: hr, grav: grav), asleep)
    }

    /// The final "up" is the night's end, handled by `bandUpCut`; this pass leaves it alone.
    func testFinalUpIsNotAnInteriorWake() {
        let state = band([(0, 4_800, 2), (4_800, 6_000, 3)])
        let hr = pulse([(0, 4_800, 64), (4_800, 6_000, 75)])
        let asleep = [StageSegment(start: 0, end: 6_000, stage: "light")]
        XCTAssertEqual(SleepStager.applyBandUpWake(asleep, start: 0, end: 6_000, bandSleepState: state, hr: hr, grav: []), asleep)
    }
}
