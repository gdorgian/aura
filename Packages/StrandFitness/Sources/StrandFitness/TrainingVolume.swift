import Foundation

/// How the sets of a period split by exercise, by muscle or by kind of muscle. Every set counts once, for its
/// main muscle, so the rows always add up to the period's total (`StrengthTotals.setsPerGroup` also gives helper
/// muscles half a set, which would not).
public enum TrainingVolume {
    public enum Grouping: String, CaseIterable, Sendable { case exercise, muscle, category }
    public enum Measure: String, Sendable { case sets, volume, reps }

    /// The four sections the Lift muscle picker uses.
    public enum Category: String, CaseIterable, Sendable {
        case push, pull, legs, trunk

        public static func of(_ group: FitnessMuscleGroup) -> Category {
            switch group {
            case .chest, .shoulders, .triceps: .push
            case .lats, .upperBack, .traps, .biceps, .forearms: .pull
            case .quads, .hamstrings, .glutes, .adductors, .abductors, .hipFlexors, .calves, .tibialis: .legs
            case .abs, .obliques, .lowerBack, .neck: .trunk
            }
        }
    }

    public enum Key: Hashable, Sendable {
        case exercise(String)
        case muscle(FitnessMuscleGroup)
        case category(Category)
        /// Sets whose exercise has no muscle.
        case unsorted
    }

    public struct Row: Equatable, Sendable {
        public let key: Key
        public let value: Double
    }

    /// A hold has no reps, and a set with no weight moved no volume.
    public static func value(_ s: FitnessStrengthSet, _ measure: Measure, bodyMassKg: Double?) -> Double {
        switch measure {
        case .sets: 1
        case .volume: StrengthTotals.volumeKg(s, bodyMassKg: bodyMassKg)
        case .reps: Double(max(0, s.reps ?? 0))
        }
    }

    /// Largest first, unsorted sets last. Rows with nothing of this measure are left out.
    public static func rows(_ sets: [FitnessStrengthSet], by grouping: Grouping, measure: Measure,
                            bodyMassKg: Double?) -> [Row] {
        var out: [Key: Double] = [:]
        for s in sets { out[key(s, grouping), default: 0] += value(s, measure, bodyMassKg: bodyMassKg) }
        return out.filter { $0.value > 0 }.map { Row(key: $0.key, value: $0.value) }.sorted { a, b in
            if (a.key == .unsorted) != (b.key == .unsorted) { return b.key == .unsorted }
            return a.value != b.value ? a.value > b.value : "\(a.key)" < "\(b.key)"
        }
    }

    static func key(_ s: FitnessStrengthSet, _ grouping: Grouping) -> Key {
        if grouping == .exercise { return .exercise(s.exerciseId) }
        guard let group = s.primaryMuscleId.flatMap(FitnessMuscleGroup.forMuscleId) else { return .unsorted }
        return grouping == .muscle ? .muscle(group) : .category(.of(group))
    }

    /// The change on the period before, as a share of it. Nil when that period was not read in full (a year ago
    /// lies before the loaded history) or held nothing to compare with.
    public static func change(_ now: Double?, before: Double?, beforeCovered: Bool) -> Double? {
        guard beforeCovered, let now, let before, before > 0 else { return nil }
        return (now - before) / before
    }
}
