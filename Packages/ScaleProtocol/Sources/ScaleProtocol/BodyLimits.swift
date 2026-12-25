import Foundation

/// What can be true for a living person. Anything else is left empty and never moved to the nearest possible value:
/// that would show a number nobody measured.
enum BodyLimits {
    static let fatPercent = 3.0...75.0
    /// Water, muscle and protein. Zero is "not measured".
    static let sharePercent = 0.0.nextUp...100.0
    static let boneKg = 0.0.nextUp...6.0
    /// Scales count visceral fat in levels up to about 60. A far larger number is a damaged field.
    static let visceralLevel = 0.0.nextUp...100.0
    /// The heaviest person ever weighed was about 635 kg, and no bathroom scale goes past 300 kg. More than this
    /// is a damaged number, and it would spoil the wearer's history.
    static let weightKg = 0.0.nextUp...500.0

    static func possible(_ value: Double?, _ range: ClosedRange<Double>) -> Double? {
        value.flatMap { range.contains($0) ? $0 : nil }
    }

    /// 0 stands for unknown. No body value means anything without a height and an age, whether the app or the
    /// scale works it out.
    static func knowsBody(_ user: ScaleUser) -> Bool {
        user.age > 0 && user.heightCm > 0 && user.heightCm.isFinite
    }

    /// Empties every value that cannot be true. The weight stays as it is.
    static func removeImpossible(from reading: inout ScaleMeasurement) {
        let positive = 0.0.nextUp...Double.greatestFiniteMagnitude
        reading.resistanceOhm = possible(reading.resistanceOhm, positive)
        reading.bodyFatPercent = possible(reading.bodyFatPercent, fatPercent)
        reading.waterPercent = possible(reading.waterPercent, sharePercent)
        reading.musclePercent = possible(reading.musclePercent, sharePercent)
        reading.boneKg = possible(reading.boneKg, boneKg)
        reading.visceralFat = possible(reading.visceralFat, visceralLevel)
        reading.basalMetabolismKcal = possible(reading.basalMetabolismKcal, positive)
        if let lean = reading.fatFreeMassKg, !(lean > 0 && lean < reading.weightKg) { reading.fatFreeMassKg = nil }
    }
}
