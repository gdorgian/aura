import Foundation
import WhoopProtocol
import WhoopStore

/// Re-score a manual workout's HR-derived metrics (avg/peak HR, strain, calories) from the HR samples
/// now available for its time window.
///
/// Why: a manually-started workout is scored at *save* time from the live HR captured during the
/// session. On a WHOOP 5.0/MG the live stream is sparse and intermittent, so only a handful of samples
/// land in the window — calories collapse toward ~1 kcal, the average is off, and strain is empty
/// (#137). The strap *does* bank its own HR to flash and offloads it on the next sync; once that denser
/// HR covers the workout's window, this recomputes the workout from it.
///
/// Pure + deterministic (no store, no I/O) so it's unit-tested directly. The caller (the post-sync
/// scoring pass) decides which workouts to feed it — under-scored `manual` ones — reads the window's
/// HR, and only persists when the result is a genuine improvement. The scoring formulas mirror the
/// app's `endWorkout` exactly (same `StrainScorer` + `Calories.estimateBoutCalories`).
public enum ManualWorkoutRescore {

    public struct Scored: Equatable {
        public let avgHr: Int
        public let maxHr: Int
        public let strain: Double?
        public let kcal: Double?
        public init(avgHr: Int, maxHr: Int, strain: Double?, kcal: Double?) {
            self.avgHr = avgHr; self.maxHr = maxHr; self.strain = strain; self.kcal = kcal
        }
    }

    /// At/under this many kcal a manual workout looks like the #137 symptom (no/negligible energy).
    public static let underScoredKcalThreshold = 5.0
    /// A rescore must beat the stored calories by at least this much to be worth persisting — so a
    /// still-sparse window (recompute ≈ current) is a no-op and the pass is idempotent.
    public static let improvementMarginKcal = 1.0
    /// The post-sync pass looks only at manual workouts that started in the last this many days.
    public static let lookbackDays = 14

    /// Does this manual workout currently look under-scored (missing/negligible calories)? The gate the
    /// post-sync pass uses to decide whether to attempt a rescore at all — so well-scored workouts
    /// (a 4.0's dense live HR) are never touched.
    public static func looksUnderScored(currentKcal: Double?) -> Bool {
        (currentKcal ?? 0) <= underScoredKcalThreshold
    }

    /// Under this share of what the saved average heart rate asks for, live readings were missing.
    static let missedReadingsShare = 0.7

    /// Whether the saved calories are far under what the session's own average heart rate and length ask for: the live
    /// stream dropped out, so most of the session was never counted (33 min at 162 bpm saved as 27 kcal). Read from the
    /// row alone, so a session scored from a full stream costs no heart rate read.
    public static func missedReadings(currentKcal: Double?, avgHr: Int?, durationS: Double?, profile: UserProfile,
                                      hrMax: Double, restingHR: Double?) -> Bool {
        guard let avgHr, let durationS, durationS > 0 else { return false }
        let steady = stride(from: 0, through: Int(durationS), by: 60).map { HRSample(ts: $0, bpm: avgHr) }
        let expected = Calories.estimateBoutCalories(steady, profile: profile, hrmax: hrMax, restingHR: restingHR).0
        return (currentKcal ?? 0) < expected * missedReadingsShare
    }

    /// Recompute avg/peak HR, strain and calories from `windowSamples` (the HR now stored for the
    /// workout's [start, end]). Returns nil when there are too few samples to score meaningfully — i.e.
    /// nothing better than what we already had.
    /// `restingHR` is the wearer's MEASURED resting HR (#950): the strain %HRR denominator needs it, and the
    /// calories model's active-vs-resting threshold sits at resting + `Calories.activeHRRFraction` of the reserve, and both used to silently fall back to a hardcoded 60 here while the
    /// DAY total was scored against the measured value — so a fit wearer's workout was systematically
    /// under-scored relative to the very day it sat in. nil keeps the old default (a cold start with no
    /// measured resting yet), so existing callers are byte-identical until they thread one.
    public static func scored(windowSamples: [HRSample], profile: UserProfile, hrMax: Double,
                              restingHR: Double? = nil,
                              // #1545: see WorkoutDetector.detect — Edwards by default, threaded by the app.
                              effortMethod: StrainScorer.Method = .edwards) -> Scored? {
        guard windowSamples.count >= 2 else { return nil }
        let bpms = windowSamples.map(\.bpm)
        let avg = Int((Double(bpms.reduce(0, +)) / Double(bpms.count)).rounded())
        let peak = bpms.max() ?? 0
        let strain = StrainScorer.strain(windowSamples, maxHR: hrMax,
                                         restingHR: restingHR ?? StrainScorer.defaultRestingHR,
                                         method: effortMethod.forWorkout, sex: profile.sex)
        let kcalRaw = Calories.estimateBoutCalories(windowSamples, profile: profile,
                                                    hrmax: hrMax, restingHR: restingHR).0
        return Scored(avgHr: avg, maxHr: peak, strain: strain, kcal: kcalRaw > 0 ? kcalRaw : nil)
    }

    /// Is `scored` a worthwhile improvement over the stored row? Two ways to qualify:
    ///  - Strictly more energy (denser HR ⇒ higher), so a sparse-window recompute that lands ≈ the
    ///    current value is rejected, keeping the pass idempotent and incapable of *lowering* a workout's
    ///    numbers. This is the default and the ONLY path for a plain 2-arg call.
    ///  - A strain-only fill (opt-in via `allowStrainOnlyFill`): the row has NO strain (`currentStrain ==
    ///    nil`) yet the recompute produced one. This is the merged-row case (#137/merge), a merged
    ///    workout's kcal is the SUM of its inputs, so it never looks under-scored, yet its strain is nil
    ///    forever. When strain is the only gain we still persist so Effort renders, without lowering the
    ///    summed kcal (the caller keeps the existing kcal). Gated so a normal rescore's contract is
    ///    unchanged: without the flag, only a strict kcal improvement counts.
    ///
    /// `kcalTyped`: the wearer typed the stored calories. Then a higher recompute is no gain, because the
    /// typed value stays (`keptKcal`); only the strain-only fill can qualify the row.
    public static func improves(_ scored: Scored, over currentKcal: Double?,
                                currentStrain: Double? = nil, allowStrainOnlyFill: Bool = false,
                                kcalTyped: Bool = false) -> Bool {
        if !keepsTypedKcal(currentKcal, kcalTyped: kcalTyped),
           let newK = scored.kcal, newK > (currentKcal ?? 0) + improvementMarginKcal { return true }
        // Strain-only improvement: fill a missing strain even when kcal doesn't beat the stored sum.
        return allowStrainOnlyFill && currentStrain == nil && scored.strain != nil
    }

    /// The calories to store after a rescore. A typed value is never replaced; otherwise the recompute
    /// is taken only when it beats the stored value by the margin, so a summed (merged) kcal is never
    /// lowered.
    public static func keptKcal(_ scored: Scored, currentKcal: Double?, kcalTyped: Bool = false) -> Double? {
        if keepsTypedKcal(currentKcal, kcalTyped: kcalTyped) { return currentKcal }
        let beatsStored = (scored.kcal ?? 0) > (currentKcal ?? 0) + improvementMarginKcal
        return beatsStored ? scored.kcal : currentKcal
    }

    /// A typed flag counts only while the row still holds calories: with none left there is nothing
    /// typed to keep, and the estimate may fill the row.
    private static func keepsTypedKcal(_ currentKcal: Double?, kcalTyped: Bool) -> Bool {
        kcalTyped && currentKcal != nil
    }

    /// The average heart rate to store after a rescore: one the wearer typed stays, else the strap's.
    /// Strain and calories are scored from the window's samples, never from this figure.
    public static func keptAvgHr(_ scored: Scored, currentAvgHr: Int?, avgHrTyped: Bool = false) -> Int {
        if avgHrTyped, let typed = currentAvgHr { return typed }
        return scored.avgHr
    }

    /// The row "Edit time or activity" saves. `built` carries the new times and sport; every other field
    /// comes from `old`, so a save never drops one (#1444).
    ///  - Notes, steps, zones and distance stay. This pass never measures steps or zones. With the times
    ///    unchanged the duration stays too, since a recorded session's paused time is not in its span.
    ///  - Calories and an average heart rate the wearer typed stay, with their marks.
    ///  - What the strap measured or estimated for the old window (calories, average and peak heart rate,
    ///    strain) stays when the times did not change. When they changed and the new start is inside
    ///    `lookbackDays`, those figures are cleared, and this pass scores them for the new window. An older
    ///    window is never scored again, so the old figures stay rather than leave the session empty.
    ///  - `strapMeasured` is false for an imported session: its figures came from the other source, and the
    ///    strap may not have been worn for it, so they always stay.
    public static func rowAfterSessionEdit(_ built: WorkoutRow, from old: WorkoutRow, strapMeasured: Bool,
                                           now: Int) -> WorkoutRow {
        let moved = built.startTs != old.startTs || built.endTs != old.endTs
        let rescored = strapMeasured && moved && built.startTs >= now - lookbackDays * 86_400
        let kcalTyped = old.kcalTyped == true && old.energyKcal != nil
        let avgHrTyped = old.avgHrTyped == true && old.avgHr != nil
        // Unmoved times keep the active duration: a recorded session's pauses are not in the span.
        return WorkoutRow(startTs: built.startTs, endTs: built.endTs, sport: built.sport, source: built.source,
                          durationS: moved ? built.durationS : (old.durationS ?? built.durationS),
                          energyKcal: rescored && !kcalTyped ? nil : old.energyKcal,
                          avgHr: rescored && !avgHrTyped ? nil : old.avgHr,
                          maxHr: rescored ? nil : old.maxHr, strain: rescored ? nil : old.strain,
                          distanceM: built.distanceM, zonesJSON: old.zonesJSON, notes: old.notes,
                          steps: old.steps, kcalTyped: kcalTyped ? true : nil,
                          avgHrTyped: avgHrTyped ? true : nil)
    }
}
