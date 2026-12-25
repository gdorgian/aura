import Foundation

/// A body scan set against the scale's own reading of the same day. Its difference in body fat is added to every
/// reading of that scale as it is shown; what the scale measured is never rewritten, so it can be taken off again.
public struct ScanCalibration: Codable, Equatable, Sendable {
    /// The day of the scan and the weigh-in, yyyy-MM-dd.
    public var day: String
    public var scanFatPercent: Double
    /// Points of body fat to add, by scale and formula (`key`): each formula errs by its own amount.
    public var offsets: [String: Double]

    /// A larger gap than this is a slip of the finger or another person, not a scale's error.
    public static let largestOffset = 15.0
    public static let fatRange = 3.0...70.0

    public static func key(scale: String, formula: String?) -> String {
        formula.map { scale + "/" + $0 } ?? scale
    }

    /// Nil when the scan or every difference is out of range. `scaleFat` is the scale's uncorrected body fat by key.
    public init?(day: String, scanFatPercent: Double, scaleFat: [String: Double]) {
        guard Self.fatRange.contains(scanFatPercent) else { return nil }
        let near = scaleFat.mapValues { scanFatPercent - $0 }.filter { abs($0.value) <= Self.largestOffset }
        guard !near.isEmpty else { return nil }
        self.day = day
        self.scanFatPercent = scanFatPercent
        offsets = near
    }

    public func fat(_ percent: Double, key: String) -> Double {
        guard let offset = offsets[key] else { return percent }
        return min(Self.fatRange.upperBound, max(Self.fatRange.lowerBound, percent + offset))
    }

    /// The composition with the scan's body fat. Fat and fat-free mass add up to the weight again, and the parts of
    /// the fat-free mass keep their shares of it. Score, body age, visceral fat and metabolism stay the scale's own.
    public func apply(to c: S400Composition, weightKg: Double, key: String) -> S400Composition {
        guard offsets[key] != nil, weightKg > 0, let before = c.bodyFatPercent else { return c }
        let percent = fat(before, key: key)
        let lean = weightKg * (1 - percent / 100)
        let leanBefore = c.fatFreeMassKg ?? weightKg * (1 - before / 100)
        guard leanBefore > 0 else { return c }
        let share = lean / leanBefore
        var out = c
        out.bodyFatPercent = percent
        out.fatMassKg = weightKg - lean
        out.fatFreeMassKg = lean
        out.waterKg = c.waterKg.map { $0 * share }
        out.waterPercent = c.waterPercent.map { $0 * share }
        out.skeletalMuscleKg = c.skeletalMuscleKg.map { $0 * share }
        out.softLeanMassKg = c.softLeanMassKg.map { $0 * share }
        out.proteinKg = c.proteinKg.map { $0 * share }
        out.proteinPercent = c.proteinPercent.map { $0 * share }
        out.boneKg = c.boneKg.map { $0 * share }
        return out
    }
}
