import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

/// #137 — the pure re-score logic: recompute an under-sampled manual workout's metrics from the denser
/// HR now available for its window, conservatively and idempotently.
final class ManualWorkoutRescoreTests: XCTestCase {

    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 30, sex: "male")

    /// A dense, moderately-hard window scores real calories + strain (the 5/MG case after offload).
    func testScoresDenseWindow() {
        // 20 minutes at ~140 bpm, 1 Hz.
        let samples = (0..<1200).map { HRSample(ts: 1_000 + $0, bpm: 140) }
        let s = ManualWorkoutRescore.scored(windowSamples: samples, profile: profile, hrMax: 190)
        XCTAssertNotNil(s)
        XCTAssertEqual(s?.avgHr, 140)
        XCTAssertEqual(s?.maxHr, 140)
        XCTAssertNotNil(s?.kcal)
        XCTAssertGreaterThan(s?.kcal ?? 0, 50)   // a 20-min Z3 bout burns well over 50 kcal
        XCTAssertNotNil(s?.strain)
    }

    /// #499 — Avg HR is the TRUE arithmetic mean of the actual HR trace, not a zone-weighted or partial
    /// estimate. This is the property that keeps the displayed average consistent with the graph / zones
    /// / effort (all of which read the same per-second samples). A varied trace (so a zone-weighted or
    /// truncated average would give a different answer) must still come out as the plain mean.
    func testAvgHrIsTrueMeanOfVariedTrace() {
        // Asymmetric ramp: 60 s climbing 100→159 then 60 s at 180. Plain mean ≠ midpoint, ≠ peak, ≠ any
        // zone-weighted figure — only the arithmetic mean of every sample is correct.
        let climb = (0..<60).map { HRSample(ts: 1_000 + $0, bpm: 100 + $0) }   // 100,101,…,159
        let hold  = (0..<60).map { HRSample(ts: 1_060 + $0, bpm: 180) }         // 180 ×60
        let samples = climb + hold
        let expectedMean = Int((Double(samples.map(\.bpm).reduce(0, +)) / Double(samples.count)).rounded())
        let s = ManualWorkoutRescore.scored(windowSamples: samples, profile: profile, hrMax: 190)
        XCTAssertEqual(s?.avgHr, expectedMean)          // == mean of the trace (154.75 → 155)
        XCTAssertEqual(s?.maxHr, 180)                   // == true peak of the trace
        XCTAssertNotEqual(s?.avgHr, 180)                // NOT the peak
        XCTAssertNotEqual(s?.avgHr, (100 + 180) / 2)    // NOT the min/max midpoint
    }

    /// Too few samples → nil (nothing better than what we had; never fabricate from one reading).
    func testTooFewSamplesReturnsNil() {
        XCTAssertNil(ManualWorkoutRescore.scored(windowSamples: [HRSample(ts: 1, bpm: 130)],
                                                 profile: profile, hrMax: 190))
        XCTAssertNil(ManualWorkoutRescore.scored(windowSamples: [], profile: profile, hrMax: 190))
    }

    /// The under-scored gate: only missing/negligible calories qualify; a normal workout never does.
    func testLooksUnderScoredGate() {
        XCTAssertTrue(ManualWorkoutRescore.looksUnderScored(currentKcal: nil))
        XCTAssertTrue(ManualWorkoutRescore.looksUnderScored(currentKcal: 1.0))   // the "1 kcal" symptom
        XCTAssertTrue(ManualWorkoutRescore.looksUnderScored(currentKcal: 5.0))
        XCTAssertFalse(ManualWorkoutRescore.looksUnderScored(currentKcal: 5.01))
        XCTAssertFalse(ManualWorkoutRescore.looksUnderScored(currentKcal: 250))  // a real session
    }

    /// Only persists a strict improvement — so a sparse-window recompute (≈ current) is a no-op, the
    /// pass is idempotent, and it can never *lower* a workout's numbers.
    func testImprovesIsStrictAndMonotonic() {
        let big = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 150, strain: 12, kcal: 220)
        XCTAssertTrue(ManualWorkoutRescore.improves(big, over: nil))
        XCTAssertTrue(ManualWorkoutRescore.improves(big, over: 1))
        XCTAssertFalse(ManualWorkoutRescore.improves(big, over: 220))   // already this good → no churn
        XCTAssertFalse(ManualWorkoutRescore.improves(big, over: 219.5)) // within the margin → no churn

        let none = ManualWorkoutRescore.Scored(avgHr: 0, maxHr: 0, strain: nil, kcal: nil)
        XCTAssertFalse(ManualWorkoutRescore.improves(none, over: 1))    // no recompute ⇒ never replace
    }

    /// The merged-row case: a merged workout's kcal is the SUM of its inputs, so it never looks
    /// under-scored, yet WorkoutMerge leaves its strain nil. A recompute that produces a strain must be
    /// accepted as a STRAIN-ONLY improvement even when its kcal does NOT beat the summed value, otherwise
    /// Effort stays blank forever. And once strain exists, a re-run is a no-op (idempotent).
    func testStrainOnlyImprovementFillsMergedRow() {
        // Recompute yields a strain but a MODEST kcal that does not beat the merged sum (e.g. 300).
        let recomputed = ManualWorkoutRescore.Scored(avgHr: 130, maxHr: 150, strain: 9, kcal: 120)
        let summedKcal: Double? = 300   // merged: SUM of inputs, well past the under-scored gate

        // Strain missing on the stored row → accept (fill Effort), even though kcal < summed sum.
        XCTAssertTrue(ManualWorkoutRescore.improves(recomputed, over: summedKcal,
                                                    currentStrain: nil, allowStrainOnlyFill: true))
        // Strain already present → no churn (kcal doesn't beat the sum, strain isn't missing).
        XCTAssertFalse(ManualWorkoutRescore.improves(recomputed, over: summedKcal,
                                                     currentStrain: 9, allowStrainOnlyFill: true))

        // A recompute with NO strain can't fill anything → still no-op.
        let noStrain = ManualWorkoutRescore.Scored(avgHr: 0, maxHr: 0, strain: nil, kcal: 120)
        XCTAssertFalse(ManualWorkoutRescore.improves(noStrain, over: summedKcal,
                                                     currentStrain: nil, allowStrainOnlyFill: true))

        // The strain-only path is OPT-IN: without the flag the contract is unchanged (kcal-only), so a
        // missing-strain row does NOT qualify on a 2-arg call, and the existing rescore path is untouched.
        XCTAssertFalse(ManualWorkoutRescore.improves(recomputed, over: summedKcal))
        XCTAssertFalse(ManualWorkoutRescore.improves(recomputed, over: summedKcal, currentStrain: nil))
    }

    /// End-to-end shape of the fix: a workout saved with ~1 kcal (sparse live HR) gets rescored from a
    /// dense offloaded window, and the result both clears the under-scored gate and improves.
    func testUnderScoredWorkoutGetsRescoredFromDenseWindow() {
        let stored: Double? = 1.0
        XCTAssertTrue(ManualWorkoutRescore.looksUnderScored(currentKcal: stored))
        let dense = (0..<900).map { HRSample(ts: 2_000 + $0, bpm: 150) }   // 15 min @150
        let s = ManualWorkoutRescore.scored(windowSamples: dense, profile: profile, hrMax: 190)!
        XCTAssertTrue(ManualWorkoutRescore.improves(s, over: stored))
        // And it's idempotent: re-running over the now-good value is a no-op.
        XCTAssertFalse(ManualWorkoutRescore.improves(s, over: s.kcal))
    }

    // MARK: - Typed calories (v62)

    /// A run of 33 min at 162 bpm was saved as 27 kcal, because the live stream dropped out. Over the
    /// old 5 kcal gate, it was never scored again.
    func testARunWithMissedLiveReadingsIsScoredAgainAndThenLeftAlone() throws {
        let runner = UserProfile(weightKg: 60, heightCm: 165, age: 30, sex: "female")
        func missed(_ kcal: Double?) -> Bool {
            ManualWorkoutRescore.missedReadings(currentKcal: kcal, avgHr: 162, durationS: 1_980, profile: runner,
                                                hrMax: 187, restingHR: 59)
        }
        XCTAssertFalse(ManualWorkoutRescore.looksUnderScored(currentKcal: 27))
        XCTAssertTrue(missed(27))
        let strap = (0..<1_980).map { HRSample(ts: 1_000 + $0, bpm: $0 < 300 ? 145 : 165) }
        let s = try XCTUnwrap(ManualWorkoutRescore.scored(windowSamples: strap, profile: runner, hrMax: 187, restingHR: 59))
        XCTAssertTrue(ManualWorkoutRescore.improves(s, over: 27, currentStrain: 2))
        let kept = try XCTUnwrap(ManualWorkoutRescore.keptKcal(s, currentKcal: 27))
        XCTAssertGreaterThan(kept, 200)
        XCTAssertFalse(missed(kept))
    }

    /// Hard and easy minutes in turn, an easy walk, and a row without an average or a length, are not read again.
    func testAFullyScoredSessionIsNotReadAgain() throws {
        let traces = [(0..<2_400).map { HRSample(ts: $0, bpm: $0 / 120 % 2 == 0 ? 175 : 100) },
                      (0..<3_600).map { HRSample(ts: $0, bpm: 88) }]
        for trace in traces {
            let s = try XCTUnwrap(ManualWorkoutRescore.scored(windowSamples: trace, profile: profile, hrMax: 190, restingHR: 55))
            XCTAssertFalse(ManualWorkoutRescore.missedReadings(currentKcal: s.kcal, avgHr: s.avgHr, durationS: Double(trace.count),
                                                               profile: profile, hrMax: 190, restingHR: 55))
        }
        XCTAssertFalse(ManualWorkoutRescore.missedReadings(currentKcal: 27, avgHr: nil, durationS: 1_980, profile: profile, hrMax: 190, restingHR: 55))
        XCTAssertFalse(ManualWorkoutRescore.missedReadings(currentKcal: 27, avgHr: 150, durationS: nil, profile: profile, hrMax: 190, restingHR: 55))
    }

    /// A hand-logged row: typed kcal, no strain. The heart-rate figure beats the typed value, yet the
    /// typed value stays; the row still qualifies through the strain fill, so strain is filled.
    func testTypedKcalIsKeptButStrainIsFilled() {
        let recomputed = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 160, strain: 11, kcal: 520)
        let typed: Double? = 300
        XCTAssertTrue(ManualWorkoutRescore.improves(recomputed, over: typed, currentStrain: nil,
                                                    allowStrainOnlyFill: true, kcalTyped: true))
        XCTAssertEqual(ManualWorkoutRescore.keptKcal(recomputed, currentKcal: typed, kcalTyped: true), 300)
    }

    /// A typed value at or under the under-scored gate is also kept, and once strain is present a higher
    /// recompute is no gain, so the row is not written on every pass.
    func testSmallTypedKcalWithStrainIsLeftAlone() {
        let recomputed = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 160, strain: 11, kcal: 520)
        XCTAssertFalse(ManualWorkoutRescore.improves(recomputed, over: 4, currentStrain: 11,
                                                     allowStrainOnlyFill: true, kcalTyped: true))
        XCTAssertEqual(ManualWorkoutRescore.keptKcal(recomputed, currentKcal: 4, kcalTyped: true), 4)
    }

    /// An unmarked row behaves as before: the higher recompute replaces the stored kcal.
    func testUntypedKcalIsReplacedAsBefore() {
        let recomputed = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 160, strain: 11, kcal: 520)
        XCTAssertTrue(ManualWorkoutRescore.improves(recomputed, over: 300, currentStrain: nil,
                                                    allowStrainOnlyFill: true))
        XCTAssertEqual(ManualWorkoutRescore.keptKcal(recomputed, currentKcal: 300), 520)
        XCTAssertTrue(ManualWorkoutRescore.improves(recomputed, over: 1, currentStrain: 11,
                                                    allowStrainOnlyFill: true))
        XCTAssertEqual(ManualWorkoutRescore.keptKcal(recomputed, currentKcal: 1), 520)
        // A recompute that does not beat the stored value by the margin keeps it.
        XCTAssertEqual(ManualWorkoutRescore.keptKcal(recomputed, currentKcal: 519.5), 519.5)
    }

    /// A typed flag with no calories left keeps nothing: the estimate fills the row.
    func testTypedFlagWithoutKcalLetsTheEstimateIn() {
        let recomputed = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 160, strain: 11, kcal: 520)
        XCTAssertTrue(ManualWorkoutRescore.improves(recomputed, over: nil, currentStrain: 11,
                                                    allowStrainOnlyFill: true, kcalTyped: true))
        XCTAssertEqual(ManualWorkoutRescore.keptKcal(recomputed, currentKcal: nil, kcalTyped: true), 520)
    }

    // MARK: - Typed average heart rate (v63)

    /// A typed average stays while strain, peak heart rate and calories are still filled from the window.
    /// Strain is scored from the samples, so the typed figure cannot move it.
    func testTypedAvgHrIsKeptButStrainIsFilled() {
        let s = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 160, strain: 11, kcal: 520)
        XCTAssertEqual(ManualWorkoutRescore.keptAvgHr(s, currentAvgHr: 152, avgHrTyped: true), 152)
        XCTAssertTrue(ManualWorkoutRescore.improves(s, over: 300, currentStrain: nil, allowStrainOnlyFill: true))
        XCTAssertEqual(s.strain, 11)
        XCTAssertEqual(ManualWorkoutRescore.keptAvgHr(s, currentAvgHr: 140, avgHrTyped: false), 140)
    }

    func testUntypedOrEmptiedAvgHrTakesTheStrap() {
        let s = ManualWorkoutRescore.Scored(avgHr: 140, maxHr: 160, strain: 11, kcal: 520)
        XCTAssertEqual(ManualWorkoutRescore.keptAvgHr(s, currentAvgHr: 152), 140)
        XCTAssertEqual(ManualWorkoutRescore.keptAvgHr(s, currentAvgHr: nil, avgHrTyped: true), 140)
    }

    /// The same samples give the same strain whatever average is stored on the row.
    func testStrainDoesNotReadTheStoredAverage() {
        let samples = (0..<600).map { HRSample(ts: 1_000 + $0, bpm: 150) }
        let profile = UserProfile()
        let a = ManualWorkoutRescore.scored(windowSamples: samples, profile: profile, hrMax: 190, restingHR: 55)
        XCTAssertNotNil(a?.strain)
        XCTAssertEqual(ManualWorkoutRescore.keptAvgHr(a!, currentAvgHr: 120, avgHrTyped: true), 120)
        let b = ManualWorkoutRescore.scored(windowSamples: samples, profile: profile, hrMax: 190, restingHR: 55)
        XCTAssertEqual(a?.strain, b?.strain)
    }

    // MARK: - Edit time or activity: carry-over

    private let now = 2_000_000_000
    private func old(start: Int, kcalTyped: Bool? = nil, avgHrTyped: Bool? = nil) -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: start + 3_600, sport: "Running", source: "manual", durationS: 3_600,
                   energyKcal: 410, avgHr: 148, maxHr: 176, strain: 12.5, distanceM: 8_000,
                   zonesJSON: #"{"z1":10}"#, notes: "hills", steps: 7_200,
                   kcalTyped: kcalTyped, avgHrTyped: avgHrTyped)
    }
    private func built(start: Int, end: Int, sport: String = "Running") -> WorkoutRow {
        WorkoutRow(startTs: start, endTs: end, sport: sport, source: "manual", durationS: Double(end - start),
                   energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil, distanceM: 8_000, zonesJSON: nil,
                   notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
    }

    /// B14: a recorded run of 60 min with 15 min paused keeps its 45 active minutes through a save with
    /// the same times, also when only the sport changes.
    func testUnchangedTimesKeepTheActiveDuration() {
        let s = now - 86_400
        let o = WorkoutRow(startTs: s, endTs: s + 3_600, sport: "Running", source: "manual", durationS: 2_700,
                           energyKcal: 410, avgHr: 148, maxHr: 176, strain: 12.5, distanceM: 7_500,
                           zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        for sport in ["Running", "Trail Running"] {
            let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: s, end: s + 3_600, sport: sport), from: o,
                                                             strapMeasured: true, now: now)
            XCTAssertEqual(r.durationS, 2_700, sport)
        }
    }

    /// Same times: every field stays.
    func testTimesUnchangedKeepsEverything() {
        let o = old(start: now - 86_400)
        let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: o.startTs, end: o.endTs), from: o, strapMeasured: true, now: now)
        XCTAssertEqual(r, o)
    }

    /// Only the sport changed: everything stays, under the new sport.
    func testSportOnlyKeepsEverything() {
        let o = old(start: now - 86_400, kcalTyped: true)
        let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: o.startTs, end: o.endTs, sport: "Trail Running"),
                                                         from: o, strapMeasured: true, now: now)
        XCTAssertEqual(r.sport, "Trail Running")
        XCTAssertEqual(r.energyKcal, 410); XCTAssertEqual(r.avgHr, 148); XCTAssertEqual(r.maxHr, 176)
        XCTAssertEqual(r.strain, 12.5); XCTAssertEqual(r.zonesJSON, o.zonesJSON); XCTAssertEqual(r.steps, 7_200)
        XCTAssertEqual(r.notes, "hills"); XCTAssertEqual(r.kcalTyped, true)
    }

    /// Moved inside the look-back: the strap's figures clear so the pass scores the new window; notes,
    /// steps, zones and distance stay.
    func testTimesChangedClearsMeasuredFigures() {
        let o = old(start: now - 86_400)
        let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: o.startTs + 600, end: o.endTs), from: o, strapMeasured: true, now: now)
        XCTAssertEqual(r.startTs, o.startTs + 600); XCTAssertEqual(r.durationS, 3_000)
        XCTAssertNil(r.energyKcal); XCTAssertNil(r.avgHr); XCTAssertNil(r.maxHr); XCTAssertNil(r.strain)
        XCTAssertEqual(r.notes, "hills"); XCTAssertEqual(r.steps, 7_200)
        XCTAssertEqual(r.zonesJSON, o.zonesJSON); XCTAssertEqual(r.distanceM, 8_000)
        // The cleared row is one the pass picks up: no strain, no calories.
        XCTAssertTrue(ManualWorkoutRescore.looksUnderScored(currentKcal: r.energyKcal))
    }

    /// Moved inside the look-back: typed calories and a typed average stay, with their marks.
    func testTimesChangedKeepsTypedValues() {
        let o = old(start: now - 86_400, kcalTyped: true, avgHrTyped: true)
        let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: o.startTs, end: o.endTs + 600), from: o, strapMeasured: true, now: now)
        XCTAssertEqual(r.energyKcal, 410); XCTAssertEqual(r.kcalTyped, true)
        XCTAssertEqual(r.avgHr, 148); XCTAssertEqual(r.avgHrTyped, true)
        XCTAssertNil(r.maxHr); XCTAssertNil(r.strain)
    }

    /// An imported session moved inside the look-back: its figures came from the other source, so they stay.
    func testImportedSessionKeepsFiguresWhenMoved() {
        let o = old(start: now - 86_400)
        let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: o.startTs + 600, end: o.endTs), from: o,
                                                         strapMeasured: false, now: now)
        XCTAssertEqual(r.energyKcal, 410); XCTAssertEqual(r.avgHr, 148)
        XCTAssertEqual(r.maxHr, 176); XCTAssertEqual(r.strain, 12.5)
    }

    /// Moved, but older than the look-back: nothing would score it again, so the old figures stay.
    func testTimesChangedOutsideTheLookBackKeepsFigures() {
        let start = now - (ManualWorkoutRescore.lookbackDays + 1) * 86_400
        let o = old(start: start)
        let r = ManualWorkoutRescore.rowAfterSessionEdit(built(start: start + 600, end: o.endTs), from: o, strapMeasured: true, now: now)
        XCTAssertEqual(r.energyKcal, 410); XCTAssertEqual(r.avgHr, 148)
        XCTAssertEqual(r.maxHr, 176); XCTAssertEqual(r.strain, 12.5)
    }
}
