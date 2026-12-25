import Foundation

/// The weight and reps of one logged set. A set with no weight (or 0) is a bodyweight set.
public struct LiftLoad: Equatable, Sendable {
    public var weightKg: Double?
    public var reps: Int?

    public init(weightKg: Double?, reps: Int?) {
        self.weightKg = weightKg
        self.reps = reps
    }
}

/// What to lift on an exercise next time, from its last session: the reps-only progression rule
/// (`TrainingProgressionEngine`), then adjusted by how hard that session felt.
///
/// Advice only. The numbers the lifter types are what is saved.
public enum NextLoad {
    /// How hard last time felt, reduced to the three answers the rule can act on.
    public enum Effort: Equatable, Sendable {
        case easy, onTarget, tooHard
    }

    public enum Advice: Equatable, Sendable {
        /// The next weight up, with the reps to aim for there.
        case addWeight(toKg: Double, byKg: Double, reps: Int)
        /// The same weight (nil for bodyweight), one or more reps more.
        case addRep(weightKg: Double?, reps: Int)
        /// The same weight (nil for bodyweight) and the same reps again.
        case repeatTarget(weightKg: Double?, reps: Int)
    }

    /// Why the advice is what it is, for the line under it.
    public enum Reason: Equatable, Sendable {
        /// The reps alone decided it: no effort was stored, or it was on target.
        case reps
        /// Last time felt easy, so the weight goes up now.
        case feltEasy
        /// Last time was at the limit, so the load holds.
        case feltTooHard
    }

    public struct Suggestion: Equatable, Sendable {
        public let advice: Advice
        public let reason: Reason
        /// The reps of the sets the advice is about, in order, for "8, 8, 7 last time".
        public let lastReps: [Int]
    }

    /// The effort of an exercise's last session.
    ///
    /// Per-set RPE counts only when every working set has one (an imported or corrected session):
    /// easy when every set had 3 or more reps in reserve (RPE 7 or less), too hard when any set had none
    /// (RPE 10). The session's 1–10 rating is the fallback, on its own scale: 1–4 ("plenty left in every
    /// set") is easy, 9–10 is too hard, and 5–8 is on target. The finish sheet opens at 6, so a rating
    /// left untouched changes nothing. Nil when neither is stored.
    public static func effort(setRpe: [Double?], sessionRating: Double?) -> Effort? {
        let rated = setRpe.compactMap { $0 }
        if !rated.isEmpty, rated.count == setRpe.count {
            if rated.contains(where: { $0 >= 9.75 }) { return .tooHard }
            if rated.allSatisfy({ $0 <= 7.25 }) { return .easy }
            return .onTarget
        }
        guard let rating = sessionRating?.rounded() else { return nil }
        if rating <= 4 { return .easy }
        if rating >= 9 { return .tooHard }
        return .onTarget
    }

    /// The advice for next time, or nil when last time has no set with reps (a first time).
    ///
    /// - Parameters:
    ///   - lastSets: last time's working sets, in order.
    ///   - repsLow, repsHigh: the line's rep target. Without one, last time's own reps set the range: what
    ///     was done, up to two more, then the weight goes up.
    ///   - configured: the routine's progression setting, when it has one other than off.
    public static func suggest(lastSets: [LiftLoad], repsLow: Int?, repsHigh: Int?,
                               configured: ProgressionConfiguration?, incrementKg: Double,
                               effort: Effort?) -> Suggestion? {
        let performed = lastSets.filter { ($0.reps ?? 0) > 0 }
        let weighted = performed.filter { ($0.weightKg ?? 0) > 0 }
        if weighted.isEmpty {
            return bodyweight(performed.compactMap(\.reps), repsLow: repsLow, effort: effort)
        }
        guard let top = weighted.compactMap(\.weightKg).max() else { return nil }
        // The sets at the top weight are the ones the progression is about; lighter ones were ramps or drops.
        let reps = weighted.filter { abs(($0.weightKg ?? 0) - top) < 0.01 }.compactMap(\.reps)
        guard let fewest = reps.min() else { return nil }

        let low = repsLow ?? configured?.repsMin ?? fewest
        let high = max(low, repsHigh ?? configured?.repsMax ?? low + 2)
        let config = configured ?? ProgressionConfiguration(policy: .doubleProgression, weightIncrementKg: incrementKg,
                                                            repsMin: low, repsMax: high)
        let prescription = TrainingProgressionEngine.next(
            configuration: config,
            history: [ProgressionSession(weightKg: top, completedReps: reps,
                                         targetReps: Array(repeating: low, count: reps.count))],
            mode: .weightReps, currentWeightKg: top, currentReps: low)

        let weight = prescription.weightKg ?? top
        let base: Advice
        switch prescription.reason {
        case .topOfRepRange, .successfulSession, .exceptionalAMRAP:
            guard weight > top + 0.001 else { return nil }
            base = .addWeight(toKg: weight, byKg: weight - top, reps: prescription.reps ?? config.repsMin)
        case .addRepetition:
            base = .addRep(weightKg: top, reps: prescription.reps ?? fewest + 1)
        case .repeatTarget, .stalledDeload:
            base = .repeatTarget(weightKg: weight, reps: max(low, prescription.reps ?? low))
        default:
            return nil
        }

        switch (effort, base) {
        case (.tooHard, .addWeight), (.tooHard, .addRep):
            // At the limit: the same load and the same reps until it moves easier.
            return Suggestion(advice: .repeatTarget(weightKg: top, reps: max(low, fewest)), reason: .feltTooHard,
                              lastReps: reps)
        case (.easy, .addRep):
            // Reps to spare on every set: the weight goes up now, back at the bottom of the range.
            let next = TrainingProgressionEngine.addingIncrement(top, increment: config.weightIncrementKg)
            return Suggestion(advice: .addWeight(toKg: next, byKg: next - top, reps: low), reason: .feltEasy,
                              lastReps: reps)
        default:
            // A missed rep holds whatever the effort; an add-weight stays one.
            return Suggestion(advice: base, reason: .reps, lastReps: reps)
        }
    }

    /// Bodyweight: reps only. A missed target or a set at the limit holds, an easy session adds two,
    /// otherwise one more.
    private static func bodyweight(_ reps: [Int], repsLow: Int?, effort: Effort?) -> Suggestion? {
        guard let fewest = reps.min() else { return nil }
        if let repsLow, fewest < repsLow {
            return Suggestion(advice: .repeatTarget(weightKg: nil, reps: repsLow), reason: .reps, lastReps: reps)
        }
        switch effort {
        case .tooHard:
            return Suggestion(advice: .repeatTarget(weightKg: nil, reps: fewest), reason: .feltTooHard, lastReps: reps)
        case .easy:
            return Suggestion(advice: .addRep(weightKg: nil, reps: fewest + 2), reason: .feltEasy, lastReps: reps)
        case .onTarget, nil:
            return Suggestion(advice: .addRep(weightKg: nil, reps: fewest + 1), reason: .reps, lastReps: reps)
        }
    }
}
