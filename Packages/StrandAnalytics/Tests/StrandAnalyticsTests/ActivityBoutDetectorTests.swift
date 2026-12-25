import XCTest
@testable import StrandAnalytics

/// Synthetic sessions shaped like the ones the old detector missed, and the daily-life elevations it
/// must keep ignoring. Every series is 1 Hz with small deterministic jitter, resting 62, max 190.
final class ActivityBoutDetectorTests: XCTestCase {
    let rest = 62.0, maxHR = 190.0
    let t0 = 1_790_000_000

    /// Builds 1 Hz samples from (seconds, bpm) segments, with ±3 bpm jitter.
    func series(_ parts: [(Int, Double)], start: Int? = nil) -> [(ts: Int, bpm: Int)] {
        var out: [(ts: Int, bpm: Int)] = []
        var t = start ?? t0
        for (dur, bpm) in parts {
            for k in 0..<dur {
                out.append((t, Int((bpm + Double((t * 7 + k) % 7) - 3).rounded())))
                t += 1
            }
        }
        return out
    }

    func motion(_ hr: [(ts: Int, bpm: Int)], level: Double) -> [(ts: Int, intensity: Double)] {
        hr.map { ($0.ts, level) }
    }

    func detect(_ hr: [(ts: Int, bpm: Int)], motion m: [(ts: Int, intensity: Double)] = [],
                sleep: [ActivityBoutDetector.Span] = []) -> [ActivityBoutDetector.Bout] {
        ActivityBoutDetector.detect(hr: hr, restingBpm: rest, maxBpm: maxHR, motion: m, sleep: sleep)
    }

    // MARK: Sessions it must find

    func testLiftingWithRestsBetweenSetsIsOneStrengthSession() {
        // Ten sets: 60 s at 135, then 150 s of recovery at 88 — the rest would end the old detector's bout.
        var parts: [(Int, Double)] = [(600, 66)]
        for _ in 0..<10 { parts += [(60, 135), (150, 88)] }
        parts.append((600, 68))
        let hr = series(parts)
        let bouts = detect(hr, motion: motion(hr, level: 0.08))
        XCTAssertEqual(bouts.count, 1)
        XCTAssertGreaterThanOrEqual(bouts[0].durationMin, 30)
        XCTAssertEqual(bouts[0].sport, .strength)
        // The old confirmation detector misses it entirely.
        XCTAssertTrue(AutoWorkoutDetector.detect(hr: hr, restingBpm: 62).isEmpty)
    }

    func testSwimmingWithWallRestsIsOneSession() {
        var parts: [(Int, Double)] = [(300, 70)]
        for _ in 0..<12 { parts += [(150, 128), (40, 104)] }
        parts.append((300, 72))
        let hr = series(parts)
        let bouts = detect(hr, motion: motion(hr, level: 0.2))
        XCTAssertEqual(bouts.count, 1)
        XCTAssertGreaterThanOrEqual(bouts[0].durationMin, 36)
    }

    func testIntervalsAreOneSession() {
        var parts: [(Int, Double)] = [(300, 68), (300, 120)]
        for _ in 0..<5 { parts += [(240, 165), (180, 112)] }
        parts.append((300, 75))
        let hr = series(parts)
        let bouts = detect(hr)
        XCTAssertEqual(bouts.count, 1, "hard intervals qualify even with no motion recorded")
        XCTAssertGreaterThan(bouts[0].trimp, 20)
    }

    func testSteadyRunIsOneGenericBout() {
        // Naming a run is the classifier's job; the detector finds it and does not call it strength.
        let hr = series([(300, 70), (1800, 152), (300, 90)])
        let bouts = detect(hr, motion: motion(hr, level: 0.3))
        XCTAssertEqual(bouts.count, 1)
        XCTAssertEqual(bouts[0].sport, .activity)
    }

    func testBriskWalkIsFound() {
        // A light bout, so it needs steps since 27 Nov (no steps: dropped, see testALightBoutWithoutStepsIsDropped).
        let hr = series([(300, 72), (2100, 104), (300, 75)])
        XCTAssertEqual(ActivityBoutDetector.detect(hr: hr, restingBpm: rest, maxBpm: maxHR,
                                                   motion: motion(hr, level: 0.12),
                                                   steps: steps(hr, perMin: 100)).count, 1)
    }

    // MARK: Things it must ignore

    func testStressOrCoffeeWithoutMovementIsIgnored() {
        // Forty minutes sitting at 92 bpm: elevated, long, and not exercise.
        let hr = series([(600, 70), (2400, 92), (600, 72)])
        XCTAssertTrue(detect(hr, motion: motion(hr, level: 0.01)).isEmpty)
        XCTAssertTrue(detect(hr).isEmpty)
    }

    func testShortHardEffortIsNotAnActivity() {
        // Six minutes of stairs at 140.
        let hr = series([(600, 70), (360, 140), (600, 75)])
        XCTAssertTrue(detect(hr, motion: motion(hr, level: 0.3)).isEmpty)
    }

    func testRecordingGapIsNotExercise() {
        // Two 7-minute efforts with twenty minutes of nothing between them.
        let a = series([(420, 140)])
        let b = series([(420, 140)], start: t0 + 420 + 1200)
        XCTAssertTrue(detect(a + b).isEmpty)
    }

    func testNothingDuringSleep() {
        let hr = series([(2400, 130)])
        let sleep = [ActivityBoutDetector.Span(startSec: t0 - 3600, endSec: t0 + 600)]
        XCTAssertTrue(detect(hr, sleep: sleep).isEmpty)
    }

    func testAlreadyLoggedWorkoutIsNotDetectedAgain() {
        let hr = series([(300, 70), (1800, 150), (300, 80)])
        let logged = [ActivityBoutDetector.Span(startSec: t0 + 400, endSec: t0 + 2000)]
        XCTAssertTrue(ActivityBoutDetector.detect(hr: hr, restingBpm: rest, maxBpm: maxHR, exclude: logged).isEmpty)
    }

    func testBoundsAreTrimmedToTheEffort() {
        let hr = series([(900, 66), (1500, 150), (900, 70)])
        let b = detect(hr)[0]
        XCTAssertEqual(Double(b.startSec - t0), 900, accuracy: 60)
        XCTAssertEqual(Double(b.endSec - (t0 + 2400)), 0, accuracy: 120)
    }

    func testFitterWearerEasySessionStillCounts() {
        // Resting 45: an easy 40-minute spin at 105 is 0.41 of reserve — work, though only +60 over rest
        // would be needed by the old rule and a less fit wearer would sit higher. A light bout, so it needs
        // steps since 27 Nov: an easy jog or elliptical session.
        let hr = series([(300, 50), (2400, 105), (300, 52)])
        let bouts = ActivityBoutDetector.detect(hr: hr, restingBpm: 45, maxBpm: 190, steps: steps(hr, perMin: 50))
        XCTAssertEqual(bouts.count, 1)
    }

    // MARK: Walks and runs from steps

    /// Builds 1 Hz step-counter samples from (seconds, steps a minute, strap class) segments.
    func stepSeries(_ parts: [(Int, Int, Int)], start: Int? = nil, from counter: Int = 5_000)
        -> [(ts: Int, counter: Int, activityClass: Int?)] {
        var out: [(ts: Int, counter: Int, activityClass: Int?)] = []
        var t = start ?? t0, c = counter, owed = 0
        for (dur, perMin, cls) in parts {
            for _ in 0..<dur {
                owed += perMin
                c += owed / 60
                owed %= 60
                out.append((t, c, cls))
                t += 1
            }
        }
        return out
    }

    func walks(_ hr: [(ts: Int, bpm: Int)], _ steps: [(ts: Int, counter: Int, activityClass: Int?)],
               sleep: [ActivityBoutDetector.Span] = []) -> [ActivityBoutDetector.Bout] {
        ActivityBoutDetector.detect(hr: hr, restingBpm: rest, maxBpm: maxHR, steps: steps, sleep: sleep)
    }

    func testEasyWalkUnderTheStartLineIsFoundFromSteps() {
        // 90 bpm is 0.22 of reserve: heart rate alone never starts a bout.
        let hr = series([(600, 70), (900, 90), (600, 70)])
        let steps = stepSeries([(600, 0, 0), (900, 104, 1), (600, 0, 0)])
        XCTAssertTrue(detect(hr).isEmpty)
        let bouts = walks(hr, steps)
        XCTAssertEqual(bouts.count, 1)
        XCTAssertEqual(bouts.first?.sport, .walk)
        XCTAssertEqual(Double((bouts.first?.startSec ?? 0) - (t0 + 600)), 0, accuracy: 60)
        XCTAssertEqual(Double((bouts.first?.endSec ?? 0) - (t0 + 1500)), 0, accuracy: 60)
        XCTAssertEqual(Double(bouts.first?.avgBpm ?? 0), 90, accuracy: 3)
    }

    func testAShortStopDoesNotSplitAWalk() {
        let hr = series([(2400, 90)])
        let steps = stepSeries([(420, 100, 1), (120, 0, 0), (480, 100, 1), (1380, 0, 0)])
        let bouts = walks(hr, steps)
        XCTAssertEqual(bouts.count, 1)
        XCTAssertEqual(Double(bouts.first?.durationMin ?? 0), 17, accuracy: 1)
    }

    func testStopAndGoWalkingIsNotLogged() {
        // Three minutes walking, eight shuffling, four walking: the shape of a walk round a shop.
        let hr = series([(1800, 90)])
        let steps = stepSeries([(180, 100, 1), (480, 14, 0), (240, 100, 1), (900, 0, 0)])
        XCTAssertTrue(walks(hr, steps).isEmpty)
    }

    func testWalkingToTheKitchenIsNotLogged() {
        let hr = series([(1800, 85)])
        let steps = stepSeries([(600, 0, 0), (300, 100, 1), (900, 0, 0)])
        XCTAssertTrue(walks(hr, steps).isEmpty)
    }

    func testTheStrapsRunClassMakesItARun() {
        let hr = series([(300, 70), (1200, 150), (300, 80)])
        let steps = stepSeries([(300, 0, 0), (1200, 160, 2), (300, 0, 0)])
        let bouts = walks(hr, steps)
        XCTAssertEqual(bouts.count, 1)
        XCTAssertEqual(bouts.first?.sport, .run)
    }

    func testAWalkInsideALongerSessionStaysOneSession() {
        // Ten minutes on a treadmill inside a 40-minute session at a working pulse.
        let hr = series([(300, 70), (2400, 135), (300, 75)])
        let steps = stepSeries([(300, 0, 0), (600, 100, 1), (2100, 5, 0)])
        let bouts = walks(hr, steps)
        XCTAssertEqual(bouts.count, 1)
        XCTAssertNotEqual(bouts.first?.sport, .walk)
        XCTAssertGreaterThan(bouts.first?.durationMin ?? 0, 30)
    }

    func testALongWalkReplacesTheShortBoutInsideIt() {
        // Forty minutes walking; the pulse is over the start line for twelve of them (a hill).
        let hr = series([(300, 70), (840, 92), (720, 112), (840, 92), (300, 70)])
        let steps = stepSeries([(300, 0, 0), (2400, 104, 1), (300, 0, 0)])
        let bouts = walks(hr, steps)
        XCTAssertEqual(bouts.count, 1)
        XCTAssertEqual(bouts.first?.sport, .walk)
        XCTAssertEqual(Double(bouts.first?.durationMin ?? 0), 40, accuracy: 2)
    }

    func testNoWalkDuringSleep() {
        let hr = series([(1800, 90)])
        let steps = stepSeries([(1800, 100, 1)])
        let sleep = [ActivityBoutDetector.Span(startSec: t0 - 3600, endSec: t0 + 600)]
        XCTAssertTrue(walks(hr, steps, sleep: sleep).isEmpty)
    }

    func testACounterResetOrAGapAddsNoSteps() {
        let hr = series([(1800, 85)])
        // The counter jumps by 5,000 every minute and stands still between: no real steps.
        var steps: [(ts: Int, counter: Int, activityClass: Int?)] = []
        for k in 0..<1800 { steps.append((t0 + k, (k / 60) * 5_000, 0)) }
        XCTAssertTrue(walks(hr, steps).isEmpty)
        // Samples a minute apart, each 100 steps on: a gap in the recording, not a measured walk.
        let sparse = (0..<30).map { (ts: t0 + $0 * 60, counter: $0 * 100, activityClass: Int?.some(1)) }
        XCTAssertTrue(walks(hr, sparse).isEmpty)
    }

    func testCyclesCountsSetsAndRests() {
        let x: [Double] = [0.1, 0.4, 0.2, 0.15, 0.42, 0.2, 0.18, 0.41, 0.19, 0.2, 0.44, 0.2]
        XCTAssertGreaterThanOrEqual(ActivityBoutDetector.cycles(x), 3)
        XCTAssertEqual(ActivityBoutDetector.cycles(Array(repeating: 0.4, count: 12)), 0)
    }

    // MARK: Light bouts need steady steps (one wearer's 21 days, 23 Nov 2026)

    /// One step sample a second, the counter rising at `perMin`, over the whole series.
    func steps(_ hr: [(ts: Int, bpm: Int)], perMin: Double) -> [(ts: Int, counter: Int, activityClass: Int?)] {
        hr.enumerated().map { i, h in (h.ts, Int(Double(i) * perMin / 60), nil) }
    }

    func detectWithSteps(_ hr: [(ts: Int, bpm: Int)], perMin: Double) -> [ActivityBoutDetector.Bout] {
        ActivityBoutDetector.detect(hr: hr, restingBpm: rest, maxBpm: maxHR,
                                    motion: motion(hr, level: 0.08), steps: steps(hr, perMin: perMin))
    }

    func testALightBoutWithFewStepsIsMovingAroundNotAWorkout() {
        let hr = series([(600, 66), (20 * 60, 108), (600, 66)])
        XCTAssertTrue(detectWithSteps(hr, perMin: 15).isEmpty)
    }

    func testALightBoutWithSteadyStepsStillCounts() {
        let hr = series([(600, 66), (20 * 60, 108), (600, 66)])
        XCTAssertEqual(detectWithSteps(hr, perMin: 40).count, 1)
    }

    func testALongLightBoutNeedsAWalkingRhythm() {
        let hr = series([(600, 66), (100 * 60, 108), (600, 66)])
        XCTAssertTrue(detectWithSteps(hr, perMin: 35).isEmpty, "an active afternoon, not a workout")
        XCTAssertEqual(detectWithSteps(hr, perMin: 50).count, 1)
    }

    func testAHardBoutIgnoresTheStepRule() {
        // Reserve ~0.6: cycling or rowing, where the wrist counts no steps.
        let hr = series([(600, 66), (20 * 60, 140), (600, 66)])
        XCTAssertEqual(detectWithSteps(hr, perMin: 0).count, 1)
    }

    func testALightBoutWithoutStepsIsDropped() {
        // WHOOP 4.0: no step counter, so heart rate alone cannot tell a light session from moving around.
        let hr = series([(600, 66), (20 * 60, 108), (600, 66)])
        XCTAssertTrue(detect(hr, motion: motion(hr, level: 0.08)).isEmpty)
    }

    func testAHardBoutWithoutStepsIsStillFound() {
        let hr = series([(600, 66), (20 * 60, 140), (600, 66)])
        XCTAssertEqual(detect(hr, motion: motion(hr, level: 0.08)).count, 1)
    }
    // MARK: Once-a-minute heart rate (a Fitbit through Google)

    /// One mean a minute, `minutes` long at `bpm`, starting at `start`.
    func perMinute(_ parts: [(Int, Double)], start: Int) -> [(ts: Int, bpm: Int)] {
        var out: [(ts: Int, bpm: Int)] = []
        var t = start / 60 * 60
        for (minutes, bpm) in parts {
            for _ in 0..<minutes { out.append((t, Int(bpm))); t += 60 }
        }
        return out
    }

    func testAHardSessionInOnceAMinuteHeartRateIsFound() {
        let minutes = perMinute([(20, 66), (40, 160), (20, 70)], start: t0)
        XCTAssertTrue(ActivityBoutDetector.detect(hr: minutes, restingBpm: rest, maxBpm: maxHR).isEmpty,
                      "as plain samples a minute mean covers 15 s, under the 20 s a minute needs")
        let bouts = ActivityBoutDetector.detect(hr: [], minuteHr: minutes, restingBpm: rest, maxBpm: maxHR)
        XCTAssertEqual(bouts.count, 1)
        XCTAssertGreaterThanOrEqual(bouts[0].durationMin, 38)
    }

    func testTheStrapsSecondsWinAMinuteBothCover() {
        let strap = series([(600, 66)], start: t0 / 60 * 60)
        let fitbit = perMinute([(10, 170)], start: t0)
        let minutes = ActivityBoutDetector.bin(hr: strap, minuteHr: fitbit, motion: [])
        XCTAssertEqual(minutes.count, 10)
        XCTAssertTrue(minutes.allSatisfy { $0.mean < 80 }, "the strap's own minutes, never the Fitbit's")
    }

    func testAMinuteMeanFillsAMinuteTheStrapMissed() {
        let strap = series([(300, 66)], start: t0 / 60 * 60)
        let fitbit = perMinute([(10, 150)], start: t0)
        let minutes = ActivityBoutDetector.bin(hr: strap, minuteHr: fitbit, motion: [])
        XCTAssertEqual(minutes.count, 10)
        XCTAssertEqual(minutes.filter { $0.mean > 140 }.count, 5, "the five minutes after the strap stopped")
    }
}
