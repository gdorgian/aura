import Foundation

/// Aura's own estimate of body composition from one resistance at about 50 kHz, for scales whose maker's formula
/// is unknown. Every equation was fitted on currents from hand to foot; a scale measures from foot to foot, so
/// the result follows a person's trend better than it hits the true value.
enum StandardImpedance {
    /// Outside this the number is a bad contact or a fault and says nothing about a body.
    static let bodyRange = 200.0...1500.0
    /// Bone mineral in the fat-free body, for men and women alike, as assumed by Wang et al., Am J Physiol
    /// Endocrinol Metab 2003;284:E267-E273. An average, not something the scale measured.
    static let boneShare = 0.056

    struct Estimate {
        let fatFreeKg: Double
        let waterKg: Double
        let skeletalMuscleKg: Double
        let restingKcal: Double
        let fatPercent: Double
    }

    /// Fills everything that can be told from the resistance. With an unknown height or age, or a resistance no
    /// body has, nothing is filled, the resistance included. When the estimate itself is impossible only the
    /// resistance is kept.
    static func apply(to measurement: inout ScaleMeasurement, resistance: Double, user: ScaleUser) {
        let weight = measurement.weightKg
        guard weight > 0, weight.isFinite, BodyLimits.knowsBody(user), bodyRange.contains(resistance)
        else { return }
        measurement.resistanceOhm = resistance
        guard let e = estimate(weightKg: weight, resistance: resistance, user: user) else { return }

        measurement.bodyFatPercent = e.fatPercent
        measurement.fatFreeMassKg = e.fatFreeKg
        measurement.waterPercent = 100 * e.waterKg / weight
        measurement.musclePercent = 100 * e.skeletalMuscleKg / weight
        measurement.boneKg = boneShare * e.fatFreeKg
        measurement.basalMetabolismKcal = e.restingKcal
        BodyLimits.removeImpossible(from: &measurement)
    }

    /// Weight, resistance and everything that follows from them. Nil when there is no estimate.
    static func reading(weightKg: Double, ohm: Double, user: ScaleUser) -> ScaleMeasurement? {
        var reading = ScaleMeasurement(weightKg: weightKg)
        apply(to: &reading, resistance: ohm, user: user)
        return reading.bodyFatPercent == nil ? nil : reading
    }

    /// Nil when the body fat comes out where no living person is: the other values rest on the same resistance.
    static func estimate(weightKg w: Double, resistance r: Double, user: ScaleUser) -> Estimate? {
        let index = user.heightCm * user.heightCm / r
        let men = user.male

        // Sun et al., Am J Clin Nutr 2003;77:331-340: 1829 people of 12 to 94 years, multicomponent model.
        // Fat-free mass in kg and body water in litres.
        let fatFree = men ? -10.68 + 0.65 * index + 0.26 * w + 0.02 * r
                          : -9.53 + 0.69 * index + 0.17 * w + 0.02 * r
        let litres = men ? 1.20 + 0.45 * index + 0.18 * w
                         : 3.75 + 0.45 * index + 0.11 * w

        // Janssen et al., J Appl Physiol 2000;89:465-471: 388 people of 18 to 86 years against MRI.
        let muscle = 0.401 * index + (men ? 3.825 : 0) - 0.071 * Double(user.age) + 5.102

        // Cunningham, Am J Clin Nutr 1991;54:963-969.
        let resting = 370 + 21.6 * fatFree

        let fat = 100 * (1 - fatFree / w)
        guard BodyLimits.fatPercent.contains(fat) else { return nil }
        // A litre of water counts as a kilogram.
        return Estimate(fatFreeKg: fatFree, waterKg: litres, skeletalMuscleKg: muscle,
                        restingKcal: resting, fatPercent: fat)
    }
}
