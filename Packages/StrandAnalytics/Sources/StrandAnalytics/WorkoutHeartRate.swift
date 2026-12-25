import Foundation
import WhoopProtocol

// MARK: - The heart rate of a workout its source brought without one
//
// A workout from Apple Health, Strava, Hevy or a file often carries no heart rate, or only the watch's. The strap
// was on the wrist through it, so its trace can say what the session was. One rule for every such workout, so the
// same session gets the same Effort however it arrived:
//
// - The strap's trace answers when it covers at least 80 % of the workout's minutes; otherwise the source's own
//   beats (an Apple Watch's), under the same coverage. The two are never mixed: one stream answers average, peak
//   and Effort together, so the three can always be reconciled. The strap goes first because every other Effort
//   Aura shows is the strap's, so a workout stays on the day's scale.
// - Effort is scored with the workout method (`Method.forWorkout`, as a live session is) against that day's own
//   resting heart rate, or the nearest day's within 3 days. Without one, Effort stays empty: an old session must
//   not be scored against today's rate or a default.

public enum WorkoutHeartRate {

    /// Which stream answered.
    public enum Origin: String, Sendable { case strap, watch }

    public struct Reading: Equatable, Sendable {
        public let avg: Int
        public let peak: Int
        public let effort: Double?
        public let origin: Origin
    }

    /// Share of a workout's minutes a stream must carry a reading in.
    public static let minCoverage = 0.8
    /// Days either side a resting rate may stand in for the workout day's own.
    public static let restingWindowDays = 3

    /// Share of the minutes of `[start, end)` with at least one reading.
    public static func coverage(_ samples: [HRSample], start: Int, end: Int) -> Double {
        let minutes = max(1, (end - start + 59) / 60)
        let covered = Set(samples.lazy.filter { $0.ts >= start && $0.ts < end }.map { ($0.ts - start) / 60 })
        return Double(covered.count) / Double(minutes)
    }

    /// The stream that describes the session: the strap when it covers the window, else the watch, else none.
    public static func choose(strap: [HRSample], watch: [HRSample], start: Int, end: Int)
        -> (samples: [HRSample], origin: Origin)? {
        let inWindow: ([HRSample]) -> [HRSample] = { $0.filter { $0.ts >= start && $0.ts < end } }
        let s = inWindow(strap), w = inWindow(watch)
        if coverage(s, start: start, end: end) >= minCoverage { return (s, .strap) }
        if coverage(w, start: start, end: end) >= minCoverage { return (w, .watch) }
        return nil
    }

    /// The resting rate a session on `day` is scored against: that day's own, else the nearest within
    /// `restingWindowDays` (the earlier one on a tie), else nil.
    public static func restingRate(day: String, byDay: [String: Double]) -> Double? {
        if let own = byDay[day] { return own }
        for offset in 1...restingWindowDays {
            for d in [-offset, offset] {
                if let key = ChargeBaselines.dayKey(day, plus: d), let r = byDay[key] { return r }
            }
        }
        return nil
    }

    /// What the chosen stream says about the session; nil when neither stream covers it.
    public static func read(strap: [HRSample], watch: [HRSample], start: Int, end: Int, resting: Double?,
                            maxHR: Double?, method: StrainScorer.Method, sex: String) -> Reading? {
        guard let chosen = choose(strap: strap, watch: watch, start: start, end: end), !chosen.samples.isEmpty else {
            return nil
        }
        let bpm = chosen.samples.map(\.bpm)
        let avg = Int((Double(bpm.reduce(0, +)) / Double(bpm.count)).rounded())
        let effort = resting.flatMap {
            StrainScorer.strain(chosen.samples, maxHR: maxHR, restingHR: $0, method: method.forWorkout, sex: sex)
        }
        return Reading(avg: avg, peak: bpm.max() ?? avg, effort: effort, origin: chosen.origin)
    }
}
