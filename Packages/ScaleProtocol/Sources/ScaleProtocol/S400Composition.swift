import Foundation

public struct S400Inputs: Equatable, Sendable {
    public let age: Int
    public let male: Bool
    public let heightCm: Double
    public let weightKg: Double
    public let lowOhm: Double
    public let highOhm: Double?

    public init(age: Int, male: Bool, heightCm: Double, weightKg: Double, lowOhm: Double, highOhm: Double?) {
        self.age = age; self.male = male; self.heightCm = heightCm; self.weightKg = weightKg
        self.lowOhm = lowOhm; self.highOhm = highOhm
    }

    public var bmi: Double { weightKg / pow(heightCm / 100, 2) }
}

public struct S400Composition: Equatable, Sendable {
    public var bodyFatPercent: Double?
    public var fatMassKg: Double?
    public var fatFreeMassKg: Double?
    public var waterKg: Double?
    public var waterPercent: Double?
    public var skeletalMuscleKg: Double?
    public var softLeanMassKg: Double?
    public var proteinKg: Double?
    public var proteinPercent: Double?
    public var boneKg: Double?
    public var visceralFatLevel: Double?
    public var basalMetabolismKcal: Double?
    public var standardWeightKg: Double?
    public var bodyAge: Double?
    public var score: Double?
    public var waistHipRatio: Double?
}

public extension S400Composition {
    /// Empty, for scales that only give some of these.
    static var empty: S400Composition { S400Composition() }
}
