import Foundation
import WhoopProtocol

/// Wrap-aware step derivation from the strap's cumulative `step_motion_counter@57`, shared by the daily
/// total (`AnalyticsEngine.analyzeDay`) and any windowed total (a manual workout's `[start, end]`, #398).
///
/// `step_motion_counter@57` is a CUMULATIVE u16 motion counter: it climbs for both locomotion and some
/// non-step wrist motion, and wraps at 65536. On classed WHOOP 5/MG records, the increment ending at each
/// sample is counted only when the strap labels that sample walk (1) or run (2); still (0) and unknown are
/// rejected. A wholly unclassed legacy window retains the old counter-only estimate so pre-migration history
/// remains readable. The caller applies its per-user `stepTicksPerStep` calibration afterwards. The result is
/// still an estimate, not cloud/clinical parity.
///
/// Kept byte-for-byte in lockstep with the Kotlin twin `StepsCounter.stepsInWindow`.
public enum StepsCounter {
    private static let locomotionActivityClasses: Set<Int> = [1, 2]

    static func hasActivityClasses(_ samples: [StepSample]) -> Bool {
        samples.contains { $0.activityClass != nil }
    }

    /// Kotlin twin: `StepsCounter.shouldCountDelta`.
    static func shouldCountDelta(activityClass: Int?, hasActivityClasses: Bool) -> Bool {
        !hasActivityClasses || activityClass.map(locomotionActivityClasses.contains) == true
    }

    /// Absolute reboot/wrap guard, independent from the per-second plausibility gate below.
    public static let maxStepDelta = 512
    public static let maxTicksPerSecond = 4

    /// Kotlin twin: `StepsCounter.isPlausibleDelta`.
    static func isPlausibleDelta(previousTs: Int, currentTs: Int, delta: Int) -> Bool {
        guard delta >= 1, delta < maxStepDelta else { return false }
        let elapsed = currentTs - previousTs
        guard elapsed > 0 else { return false }
        let rateAllowance = elapsed >= maxStepDelta / maxTicksPerSecond
            ? maxStepDelta - 1
            : elapsed * maxTicksPerSecond
        return delta <= rateAllowance
    }

    /// Whether `ts` lies in one of `windows`: the `[start, end)` of sessions without footfalls (a swim, a ride),
    /// whose arm strokes and pedalling the counter takes for steps. An increment is judged by the later sample,
    /// as the activity class is.
    public static func isExcluded(_ ts: Int, by windows: [Range<Int>]) -> Bool {
        windows.contains { $0.contains(ts) }
    }

    /// Raw wrap-aware locomotion-tick total across `samples`. When any sample carries `activityClass`, each
    /// positive increment is attributed to the later sample and retained only for walk/run. When the whole
    /// window is legacy-unclassed, all valid increments retain the historical counter-only fallback. An
    /// increment inside one of `excluding` (sessions without footfalls, `DailyAnalysis.stepExclusionSpans`) is
    /// left out. Sorts by `ts` internally and returns `nil` for fewer than two samples or no retained movement.
    /// `rule` `.walks` keeps only ticks that belong to a walk (`WalkCounter`).
    public static func stepsInWindow(_ samples: [StepSample], excluding windows: [Range<Int>] = [],
                                     rule: StepRule = .counter) -> Int? {
        let sorted = samples.sorted { $0.ts < $1.ts }
        if sorted.count < 2 { return nil }
        let hasActivityClasses = hasActivityClasses(sorted)
        if rule == .walks, hasActivityClasses {
            var walks = WalkCounter()
            for i in 1..<sorted.count where !isExcluded(sorted[i].ts, by: windows) {
                walks.add(sorted[i - 1], sorted[i])
            }
            let kept = walks.finish().kept.reduce(0, +)
            return kept > 0 ? kept : nil
        }
        var total = 0
        for i in 1..<sorted.count {
            let delta = (sorted[i].counter - sorted[i - 1].counter) & 0xFFFF  // wrap-aware u16 increment
            let isLocomotion = shouldCountDelta(
                activityClass: sorted[i].activityClass,
                hasActivityClasses: hasActivityClasses)
            if isLocomotion && !isExcluded(sorted[i].ts, by: windows) && isPlausibleDelta(
                previousTs: sorted[i - 1].ts, currentTs: sorted[i].ts, delta: delta) {
                total += delta
            }
        }
        return total > 0 ? total : nil
    }
}

/// Counts the ticks that belong to a walk on a WHOOP 5.0 or MG worn on the wrist. The strap waits for about six steps
/// before it counts, then adds them at once, and an arm that only gestures or does housework gives many such short
/// groups. A walk is a run of `runSteps` or more with no pause over `runGap` seconds, or a slow or broken walk (a pram,
/// a walking frame): `stretchSteps` or more over at least `stretchSeconds` with no pause over `stretchGap`.
///
/// Fitted on every other day of 40 days from one wearer and checked on the rest (22 Dec 2026): the error against nine
/// full days of a second tracker fell from 43 % to 19 %, and in hours with 500 or more phone steps the strap still counted 100 % of them in total.
///
/// A tick can join a walk late but never leaves one, so a day's total only grows.
public struct WalkCounter {
    public static let runGap = 2, runSteps = 20
    public static let stretchGap = 20, stretchSteps = 100, stretchSeconds = 180
    /// The most ticks one second can hold: the strap's own catch-up after its first steps.
    static let maxCatchUp = 9

    /// Ticks by context: 0 outside sleep, 1 awake in a night, 2 asleep.
    private var kept = [0, 0, 0], seen = [0, 0, 0]
    private var run = [0, 0, 0]
    private var stretch = [0, 0, 0], stretchRuns = [0, 0, 0]
    private var stretchStart = 0, last: Int?

    public init() {}

    mutating func add(_ prior: StepSample, _ current: StepSample, context: Int = 0) {
        let delta = (current.counter - prior.counter) & 0xFFFF
        let elapsed = current.ts - prior.ts
        guard elapsed > 0, delta >= 1, delta < StepsCounter.maxStepDelta,
              delta <= max(Self.maxCatchUp, elapsed * StepsCounter.maxTicksPerSecond) else { return }
        if let last {
            if current.ts - last > Self.runGap { closeRun() }
            if current.ts - last > Self.stretchGap { closeStretch() }
        }
        if last == nil { stretchStart = current.ts }
        last = current.ts
        seen[context] += delta
        run[context] += delta
        stretch[context] += delta
    }

    private mutating func closeRun() {
        if run.reduce(0, +) >= Self.runSteps { for i in 0..<3 { stretchRuns[i] += run[i] } }
        run = [0, 0, 0]
    }

    private mutating func closeStretch() {
        guard let end = last else { return }
        let whole = stretch.reduce(0, +) >= Self.stretchSteps && end - stretchStart >= Self.stretchSeconds
        // Turning over in bed can look like a broken walk, so asleep only a run counts.
        for i in 0..<3 { kept[i] += whole && i < 2 ? stretch[i] : stretchRuns[i] }
        stretch = [0, 0, 0]; stretchRuns = [0, 0, 0]
        last = nil
    }

    /// The ticks kept and seen so far, by context.
    mutating func finish() -> (kept: [Int], seen: [Int]) {
        closeRun(); closeStretch()
        return (kept, seen)
    }
}
