import Foundation

/// How the big lifts compare with each other and with body weight, from the best estimated one-rep max of each
/// movement in a window. A ratio far from its usual range points at a lift lagging behind the others.
///
/// The usual ranges are coaching rules of thumb (the bench about as strong as a row; the squat about four fifths
/// of the deadlift; the overhead press about two thirds of the bench), not medical norms; the card says "usual".
public enum StrengthBalance {
    public enum Lift: String, CaseIterable, Sendable {
        case bench, squat, deadlift, overheadPress, row

        public var title: String {
            switch self {
            case .bench: "Bench press"
            case .squat: "Squat"
            case .deadlift: "Deadlift"
            case .overheadPress: "Overhead press"
            case .row: "Row"
            }
        }

        /// The exercise names that count as this lift: barbell variations of the movement, so a dumbbell bench or
        /// a leg press never stands in for it.
        static func of(_ name: String) -> Lift? {
            let n = name.lowercased()
            let barbellish = !n.contains("dumbbell") && !n.contains("cable") && !n.contains("band") && !n.contains("machine")
                && !n.contains("lever") && !n.contains("kettlebell") && !n.contains("smith")
            guard barbellish else { return nil }
            if n.contains("bench press") && !n.contains("incline") && !n.contains("decline") && !n.contains("close") { return .bench }
            if n.contains("squat") && !n.contains("front") && !n.contains("split") && !n.contains("goblet") && !n.contains("hack")
                && !n.contains("jump") && !n.contains("box") && !n.contains("overhead") && !n.contains("pistol") && !n.contains("sissy")
                && (n.contains("back squat") || n.contains("barbell") || n == "squat" || n.hasPrefix("squat ")) { return .squat }
            if n.contains("deadlift") && !n.contains("romanian") && !n.contains("stiff") && !n.contains("single")
                && !n.contains("sumo") && !n.contains("trap") && !n.contains("hex") && !n.contains("deficit") { return .deadlift }
            if (n.contains("overhead press") || n.contains("military press") || n.contains("shoulder press"))
                && !n.contains("seated") && !n.contains("push press") { return .overheadPress }
            if (n.contains("bent over row") || n.contains("barbell row") || n.contains("pendlay")) && !n.contains("one arm") { return .row }
            return nil
        }
    }

    /// One comparison: the share `numerator` is of `denominator`, against the usual range.
    public struct Ratio: Equatable, Sendable {
        public let numerator: Lift
        public let denominator: Lift
        public let value: Double
        public let usual: ClosedRange<Double>
        public var isUsual: Bool { usual.contains(value) }
        /// Which lift to bring up when the ratio is out of range.
        public var lagging: Lift? { value < usual.lowerBound ? numerator : value > usual.upperBound ? denominator : nil }
    }

    public struct Reading: Equatable, Sendable {
        /// Best estimated one-rep max per lift, in kilograms.
        public let best: [Lift: Double]
        /// Each lift's best as a multiple of body weight, when body weight is known.
        public let perBodyweight: [Lift: Double]
        public let ratios: [Ratio]
        /// Every working kilogram moved in the window: weight × reps, with body weight for bodyweight work.
        public let totalKg: Double
    }

    static let pairs: [(Lift, Lift, ClosedRange<Double>)] = [
        (.row, .bench, 0.9...1.15),
        (.squat, .deadlift, 0.75...0.9),
        (.bench, .squat, 0.65...0.8),
        (.overheadPress, .bench, 0.6...0.72),
    ]

    /// Epley's estimate, as the rest of the app uses it; capped at 12 reps, past which it means little.
    static func oneRepMax(weightKg: Double, reps: Int) -> Double? {
        guard weightKg > 0, reps > 0, reps <= 12 else { return nil }
        return reps == 1 ? weightKg : weightKg * (1 + Double(reps) / 30)
    }

    public static func reading(_ sets: [FitnessStrengthSet], bodyMassKg: Double?) -> Reading {
        var best: [Lift: Double] = [:]
        var total = 0.0
        for s in sets {
            total += StrengthTotals.volumeKg(s, bodyMassKg: bodyMassKg)
            guard let lift = Lift.of(s.exerciseId), let w = s.weightKg, let r = s.reps,
                  let e = oneRepMax(weightKg: w, reps: r) else { continue }
            best[lift] = max(best[lift] ?? 0, e)
        }
        let perBodyweight = bodyMassKg.flatMap { bm in bm > 30 ? best.mapValues { $0 / bm } : nil } ?? [:]
        let ratios = pairs.compactMap { n, d, usual -> Ratio? in
            guard let a = best[n], let b = best[d], b > 0 else { return nil }
            return Ratio(numerator: n, denominator: d, value: a / b, usual: usual)
        }
        return Reading(best: best, perBodyweight: perBodyweight, ratios: ratios, totalKg: total)
    }
}
