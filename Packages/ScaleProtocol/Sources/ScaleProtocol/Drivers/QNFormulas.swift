import Foundation

/// Composition for QN scales and their resold brands, from the maker's app as the protocol notes give it. It works in
/// single precision, and so does this: bone is a small difference of large numbers.
enum QNFormulas {
    /// The scales that send no fat of their own.
    static func addBody(to reading: inout ScaleMeasurement, weightKg: Double, user: ScaleUser, input: Float) {
        guard BodyLimits.knowsBody(user) else { return }
        let height = Float(user.heightCm), age = Float(user.age)
        let b = Float(weightKg) * 10_000 / (height * height)
        let fat, water, muscle, bone: Float
        if user.male {
            fat = b * (1.479 + 0.00044 * input) + 0.1 * age - 21.764
            water = 87.51 - 1.162 * b - 0.00813 * input + 0.07594 * age
            muscle = 74.627 - 0.811 * b - 0.00565 * input - 0.367 * age
            bone = 7.829 - 0.0855 * b - 0.000592 * input - 0.0389 * age
        } else {
            fat = b * (1.506 + 0.0003908 * input) + 0.1 * age - 12.834
            water = 77.721 - 1.148 * b - 0.00573 * input + 0.06448 * age
            muscle = 57.0 - 0.694 * b - 0.00344 * input - 0.255 * age
            bone = 7.98 - 0.0973 * b - 0.000484 * input - 0.036 * age
        }
        reading.bodyFatPercent = Double(fat)
        reading.waterPercent = Double(water)
        reading.musclePercent = Double(muscle)
        reading.boneKg = Double(bone)
        BodyLimits.removeImpossible(from: &reading)
    }

    /// The formulas above do not always take the resistance itself.
    static func input(ohm: Double, universal: Bool) -> Float {
        if universal { return Float(ohm) }
        return ohm < 410 ? 3 : 0.3 * (Float(ohm) - 400)
    }

    /// Renpho scales measure fat themselves, and the rest follows from it. Without a fat value that can be true there
    /// is nothing to start from. Where the maker's app moves a result to the edge of its range, it stays empty here.
    static func addRenphoBody(to reading: inout ScaleMeasurement, weightKg: Double, user: ScaleUser, fatPercent: Double?) {
        guard BodyLimits.knowsBody(user), let fatPercent = BodyLimits.possible(fatPercent, BodyLimits.fatPercent) else { return }
        let w = Float(weightKg), f = Float(fatPercent), male = user.male
        reading.bodyFatPercent = fatPercent
        reading.fatFreeMassKg = Double(w * (100 - f) / 100)
        reading.waterPercent = within(20...80, male ? 72.202 - 0.72223 * f : 68.651 - 0.68725 * f)
        reading.musclePercent = within(17.5...70, male ? 64.713 - 0.65508 * f : 58.390 - 0.58654 * f)

        let leanShare: Float = male ? 94.992 - 0.94969 * f : 93.988 - 0.93960 * f
        let lean = w * leanShare / 100
        let bone = w - lean - f * w / 100
        guard (0...100).contains(leanShare), (3.75...110).contains(lean), bone >= 1,
              let boneKg = BodyLimits.possible(Double(bone), BodyLimits.boneKg) else { return }
        reading.boneKg = boneKg
        let energy: Float = male ? 372.7023 + 430.9015 * bone : 370.5818 + 359.6167 * bone
        reading.basalMetabolismKcal = within(900...2500, energy.rounded())
    }

    private static func within(_ range: ClosedRange<Float>, _ value: Float) -> Double? {
        range.contains(value) ? Double(value) : nil
    }
}
