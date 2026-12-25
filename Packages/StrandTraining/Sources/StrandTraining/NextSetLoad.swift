import Foundation

/// The weight to offer for the next set of the same exercise, from the reps of the working set just
/// logged against the line's rep range.
///
/// An offer only: the weight shown or typed for the next set is never changed by it. Every weight here is
/// in the unit the wearer sees (kg or lb), the same unit as `step`.
public enum NextSetLoad {
    /// The largest rise one step may be: a step heavier than this share of the weight gives no offer.
    public static let maxRise = 0.05
    /// How much lighter the next set goes after a set that fell under the range.
    public static let cut = 0.05

    /// - Parameters:
    ///   - weight: the set's weight; nil or 0 for bodyweight.
    ///   - reps: the reps done.
    ///   - repsLow, repsHigh: the line's rep range. A single target is stored with both ends equal; a
    ///     line with no low end or no high end gets no offer.
    ///   - step: the smallest weight step the wearer can load.
    ///   - isWarmup, isDrop: what kind of set it was; neither gets an offer.
    ///   - nextWorkingSetFollows: whether another working set of the exercise is still to come.
    /// - Returns: the weight to offer, or nil when there is nothing to offer.
    public static func suggest(weight: Double?, reps: Int?, repsLow: Int?, repsHigh: Int?, step: Double,
                               isWarmup: Bool, isDrop: Bool, nextWorkingSetFollows: Bool) -> Double? {
        guard !isWarmup, !isDrop, nextWorkingSetFollows,
              let weight, weight > 0, step > 0, let reps, reps > 0,
              let low = repsLow, low > 0, let high = repsHigh, high >= low else { return nil }
        let tolerance = 1e-9
        if reps >= high {
            // Up one step, only while that step is a small share of the weight.
            return step / weight <= maxRise + tolerance ? weight + step : nil
        }
        if reps < low {
            // 5 % lighter and at least one step lighter, then down to a weight on the step.
            let lighter = min(weight * (1 - cut), weight - step)
            let next = (lighter / step + tolerance).rounded(.down) * step
            return next > tolerance ? next : nil
        }
        return nil
    }
}
