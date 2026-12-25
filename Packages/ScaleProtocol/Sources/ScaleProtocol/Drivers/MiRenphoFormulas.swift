import Foundation

/// Body composition for the scales of this group that leave it to the app. The constants are those found in
/// the makers' apps, as written in the protocol notes; a paper is named where one is known.
///
/// The makers hold their results to limits. A value beyond them stays empty here, with everything worked out from
/// it: moved to the limit it would look like a measurement.
enum MiRenphoFormulas {
    struct Person: Sendable {
        let weight: Double, ohm: Double, age: Double, height: Double, male: Bool

        /// Nil without a resistance, and when age or height is unknown: then only the weight is known.
        init?(weightKg: Double, ohm: Double, user: ScaleUser) {
            guard weightKg > 0, ohm > 0, BodyLimits.knowsBody(user) else { return nil }
            weight = weightKg; self.ohm = ohm; age = Double(user.age); height = user.heightCm; male = user.male
        }
    }

    struct Result: Equatable, Sendable {
        var fat: Double?, water: Double?, muscle: Double?, bone: Double?, fatFreeMass: Double?, visceral: Double?

        func write(to reading: inout ScaleMeasurement) {
            reading.bodyFatPercent = fat
            reading.waterPercent = water
            reading.musclePercent = muscle
            reading.boneKg = bone
            reading.fatFreeMassKg = fatFreeMass
            reading.visceralFat = visceral
        }
    }

    // MARK: Whole sets

    static func xiaomi(_ p: Person) -> Result {
        let tallFactorApplies = p.weight < 50 || p.weight > 60
        let fat = leanBasedFat(p, resistancePart: 0.0068 * p.ohm, tallWomenFactor: tallFactorApplies)
        guard vendorFatRange.contains(fat) else { return Result() }
        let bone = boneFromLean(leanEstimate(p), male: p.male)
        return Result(fat: fat, water: water(fat: fat),
                      muscle: BodyLimits.possible(skeletalMusclePercent(p), 10...60),
                      // Above this the maker's rule jumps to 8 kg.
                      bone: bone <= (p.male ? 5.2 : 5.1) ? BodyLimits.possible(bone, BodyLimits.boneKg) : nil,
                      fatFreeMass: fatFreeMass(p, fat: fat), visceral: visceralLevel(p))
    }

    static func renphoES26BB(_ p: Person) -> Result {
        let bmi = p.weight / squared(p.height / 100)
        let raw = p.male ? 1.524 * bmi + 0.103 * p.age - 21.992 - 500 / p.ohm
                         : 1.545 * bmi + 0.097 * p.age - 12.689 - 500 / p.ohm
        guard let fat = BodyLimits.possible(raw, 3...60) else { return Result() }
        let water = p.male ? 72.202 - 0.72223 * fat : 68.651 - 0.68725 * fat
        let muscle = p.male ? 64.713 - 0.65508 * fat : 58.390 - 0.58654 * fat
        let softLeanPercent = p.male ? 94.992 - 0.94969 * fat : 93.988 - 0.93960 * fat
        let softLean = BodyLimits.possible(p.weight * softLeanPercent / 100, 3.75...110)
        let bone = softLean.map { p.weight - $0 - p.weight * fat / 100 }
        return Result(fat: fat, water: BodyLimits.possible(water, 20...80), muscle: BodyLimits.possible(muscle, 17.5...70),
                      bone: BodyLimits.possible(bone, 1...6),
                      fatFreeMass: fatFreeMass(p, fat: fat))
    }

    static func oneByoneClassic(_ p: Person) -> Result {
        // The makers give no range of their own.
        guard StandardImpedance.bodyRange.contains(p.ohm) else { return Result() }
        // From 1200 ohm on the maker's term stays the same. That is a step of the formula, not a limit on its result.
        let resistancePart = p.ohm < 1200 ? 0.0068 * p.ohm : 8.16
        let raw = leanBasedFat(p, resistancePart: resistancePart, tallWomenFactor: true)
        guard let fat = BodyLimits.possible(raw, 3...45) else { return Result() }
        let lean = leanEstimate(p) - (p.male ? 3.49305 : 4.76325)
        let bone = 0.05158 * (lean > 2.2 ? lean + 0.1 : lean - 0.1)
        // Outside 10 to 60 % the resistance was not a body's.
        return Result(fat: fat, water: water(fat: fat), muscle: BodyLimits.possible(skeletalMusclePercent(p), 10...60),
                      bone: BodyLimits.possible(bone, 0.5...6),
                      fatFreeMass: fatFreeMass(p, fat: fat), visceral: visceralLevel(p))
    }

    static func oneByoneNew(_ p: Person) -> Result {
        let fat = leanBasedFat(p, resistancePart: 0.0068 * p.ohm, tallWomenFactor: true)
        guard vendorFatRange.contains(fat) else { return Result() }
        let water = BodyLimits.possible(water(fat: fat), 35...75)
        let muscle = water.map { (0.008422 * $0 * p.weight - 2.9903) / p.weight * 100 }
        return Result(fat: fat, water: water, muscle: BodyLimits.possible(muscle, BodyLimits.sharePercent),
                      bone: BodyLimits.possible(boneFromLean(leanEstimate(p), male: p.male), 0.5...6),
                      fatFreeMass: fatFreeMass(p, fat: fat), visceral: visceralLevel(p))
    }

    /// The resistance in `p` is the one at 50 kHz. The activity level is 1, the lowest the constants are
    /// known for, since the wearer's is unknown.
    static func soehnle(_ p: Person, ohm5kHz: Double) -> Result {
        let fat = 18_470 * p.weight / squared(p.height) + (p.male ? 0.250 : 0.214) * p.age
            + 0.062 * p.ohm - (p.male ? 65.5 : 55.1)
        guard vendorFatRange.contains(fat) else { return Result() }
        let h2 = squared(p.height)
        let waterKg = 0.3674 * h2 / p.ohm + 0.1753 * p.weight - 0.11 * p.age + 6.53 + (p.male ? 2.83 : 0)
        var result = Result(fat: fat, water: BodyLimits.possible(100 / p.weight * waterKg, BodyLimits.sharePercent))
        if ohm5kHz > 0 {
            let muscleKg = h2 * (0.47027 / p.ohm - 0.24196 / ohm5kHz) + 0.13796 * p.weight - 0.1152 * p.age
                + 5.12 + (p.male ? 3.6224 : 0)
            result.muscle = BodyLimits.possible(100 / p.weight * muscleKg, BodyLimits.sharePercent)
        }
        return result
    }

    // MARK: Shared parts

    /// Lean mass as the makers' apps estimate it, in kg.
    static func leanEstimate(_ p: Person) -> Double { leanWithoutResistance(p) - 0.0068 * p.ohm }

    /// The resistance that gives `lean` in `leanEstimate`.
    static func ohm(lean: Double, weightKg: Double, user: ScaleUser) -> Double {
        (9.058 * squared(user.heightCm / 100) + 12.226 + 0.32 * weightKg - lean - 0.0542 * Double(user.age)) / 0.0068
    }

    private static func leanWithoutResistance(_ p: Person) -> Double {
        9.058 * squared(p.height / 100) + 0.32 * p.weight + 12.226 - 0.0542 * p.age
    }

    private static func leanBasedFat(_ p: Person, resistancePart: Double, tallWomenFactor: Bool) -> Double {
        let offset = p.male ? 0.8 : (p.age <= 49 ? 9.25 : 7.25)
        var factor = 1.0
        if p.male {
            if p.weight < 61 { factor = 0.98 }
        } else {
            if p.weight > 60 { factor = 0.96 } else if p.weight < 50 { factor = 1.02 }
            if tallWomenFactor, p.height > 160 { factor *= 1.03 }
        }
        return 100 * (1 - (leanWithoutResistance(p) - resistancePart - offset) * factor / p.weight)
    }

    private static func water(fat: Double) -> Double {
        let share = 0.7 * (100 - fat)
        return share < 50 ? 1.02 * share : 0.98 * share
    }

    private static func boneFromLean(_ lean: Double, male: Bool) -> Double {
        let bone = 0.05158 * lean - (male ? 0.18016894 : 0.245691014)
        return bone > 2.2 ? bone + 0.1 : bone - 0.1
    }

    /// Skeletal muscle from resistance: Janssen et al., J Appl Physiol 2000;89:465-471.
    private static func skeletalMusclePercent(_ p: Person) -> Double {
        let kg = 0.401 * squared(p.height) / p.ohm + (p.male ? 3.825 : 0) - 0.071 * p.age + 5.102
        return 100 * kg / p.weight
    }

    /// Nil outside the maker's levels of 1 to 50.
    static func visceralLevel(_ p: Person) -> Double? {
        let w = p.weight, h = p.height, level: Double
        if p.male {
            level = h < 1.6 * w + 63 ? 305 * w / (0.0826 * h * h - 0.4 * h + 48) - 2.9 + 0.15 * p.age
                                     : w * (0.765 - 0.0015 * h) - 0.143 * h + 0.15 * p.age - 5
        } else {
            level = w > 0.5 * h - 13 ? 500 * w / (0.1158 * h * h + 1.45 * h - 120) - 6 + 0.07 * p.age
                                     : w * (0.691 - 0.0024 * h) - 0.027 * h + 0.07 * p.age - 10.5
        }
        return BodyLimits.possible(level, 1...50)
    }

    private static func fatFreeMass(_ p: Person, fat: Double) -> Double { p.weight * (1 - fat / 100) }

    // MARK: What a living person can have

    /// These makers' formulas do not fit a body whose fat comes out above 63 %.
    private static let vendorFatRange = 3.0...63.0

    private static func squared(_ value: Double) -> Double { value * value }
}
