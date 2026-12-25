import Foundation

/// One set against the same set of the exercise's previous session: up, down or equal.
///
/// "The same set" is the same working set by order: the first working set against the first, and so on.
/// Warm-ups and drop sets are left out on both sides, so a warm-up added today does not shift the pairs.
public enum SetTrend: Equatable, Sendable {
    case up, down, same

    /// Whether a set takes part in the comparison: a working set or a failure set, never a warm-up or a drop.
    public static func counts(isWarmup: Bool, isDrop: Bool) -> Bool { !isWarmup && !isDrop }

    /// Today's set against last time's.
    ///
    /// Same weight: the reps decide. Same reps: the weight decides. Both moved the same way: that way. Both
    /// moved opposite ways: the estimated one-rep max (Epley) decides, the same estimate as the records.
    /// A set without weight on both sides compares reps alone. Nil when either side has no reps.
    public static func compare(_ now: LiftLoad, to last: LiftLoad) -> SetTrend? {
        guard let reps = now.reps, reps > 0, let lastReps = last.reps, lastReps > 0 else { return nil }
        let weight = now.weightKg ?? 0
        let lastWeight = last.weightKg ?? 0
        let weightMove = sign(weight - lastWeight, tolerance: 0.01)
        let repsMove = sign(Double(reps - lastReps), tolerance: 0)
        if weightMove == 0 { return trend(repsMove) }
        if repsMove == 0 || repsMove == weightMove { return trend(weightMove) }
        // Heavier for fewer, or lighter for more: what the set says about strength.
        return trend(sign(epley(weight, reps) - epley(lastWeight, lastReps), tolerance: 0.25))
    }

    /// A set as the comparison sees it.
    public struct Entry: Equatable, Sendable {
        public var load: LiftLoad
        public var isWarmup: Bool
        public var isDrop: Bool

        public init(load: LiftLoad, isWarmup: Bool = false, isDrop: Bool = false) {
            self.load = load
            self.isWarmup = isWarmup
            self.isDrop = isDrop
        }
    }

    /// The trend of each of today's sets of one exercise, in order: nil for a warm-up, a drop set, or a
    /// working set past the number last time had.
    public static func trends(now: [Entry], last: [Entry]) -> [SetTrend?] {
        let previous = last.filter { counts(isWarmup: $0.isWarmup, isDrop: $0.isDrop) }.map(\.load)
        var index = 0
        return now.map { entry in
            guard counts(isWarmup: entry.isWarmup, isDrop: entry.isDrop) else { return nil }
            defer { index += 1 }
            return previous.indices.contains(index) ? compare(entry.load, to: previous[index]) : nil
        }
    }

    private static func epley(_ weight: Double, _ reps: Int) -> Double { weight * (1 + Double(reps) / 30) }

    private static func sign(_ value: Double, tolerance: Double) -> Int {
        value > tolerance ? 1 : value < -tolerance ? -1 : 0
    }

    private static func trend(_ move: Int) -> SetTrend { move > 0 ? .up : move < 0 ? .down : .same }
}
