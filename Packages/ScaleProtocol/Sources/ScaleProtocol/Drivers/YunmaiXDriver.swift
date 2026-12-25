import Foundation

/// Yunmai X (YMBS-M268) and M1827CH: broadcasts without a name.
public struct YunmaiXDriver: ScaleBroadcastDriver {
    public let id = "yunmai-x"
    public let displayName = "Yunmai X"

    /// The final frame is repeated for many seconds; only a new measurement opens the next session.
    private var sessionIsOpen = true

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        Self.record(in: ad) != nil || BroadcastScaleRules.offers(ad, service: "1320")
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        guard let record = Self.record(in: ad), let hundredths = ScaleBytes.u16be(record, 9) else { return .ignored }
        let kg = BodyLimits.possible(Double(hundredths) / 100, BodyLimits.weightKg)
        switch record[8] {
        case 1, 2:
            sessionIsOpen = true
            return .measuring(liveKg: kg)
        case 3:
            guard sessionIsOpen else { return .measuring(liveKg: nil) }
            guard let kg else { return .ignored }
            sessionIsOpen = false
            return .finished(Self.reading(kg: kg, ohm: ScaleBytes.u16be(record, 11) ?? 0, user: user))
        default:
            return .ignored
        }
    }

    /// The company id is part of the scale's address, so only the record itself can tell.
    private static func record(in ad: ScaleAdvertisement) -> [UInt8]? {
        BroadcastScaleRules.records(ad).first { isRecord($0.bytes) }?.bytes
    }

    private static func isRecord(_ b: [UInt8]) -> Bool {
        guard b.count == 14 else { return false }
        let mark = Array(b[4...6])
        return (mark == [0x0B, 0x74, 0x17] || mark == [0x06, 0x52, 0x11]) && b[7...12].reduce(0, ^) == b[13]
    }

    private static func reading(kg: Double, ohm: Int, user: ScaleUser) -> ScaleMeasurement {
        var m = ScaleMeasurement(weightKg: kg)
        guard ohm > 0, BodyLimits.knowsBody(user) else { return m }
        m.resistanceOhm = Double(ohm)
        if let fat = YunmaiFormula.bodyFat(kg: kg, ohm: Double(ohm), user: user) {
            YunmaiFormula.apply(to: &m, fat: fat, user: user)
        }
        return m
    }
}

/// The maker's formulas (protocol notes, section 3.2), for the X and the Mini.
enum YunmaiFormula {
    static let possibleFat = 5.0...75.0

    /// Nil when the result is outside what the maker accepts.
    static func bodyFat(kg: Double, ohm: Double, user: ScaleUser) -> Double? {
        guard BodyLimits.knowsBody(user), ohm > 0 else { return nil }
        let metres = user.heightCm / 100
        let excess = (ohm - 100) / 100
        let fat = 1.5 * kg / (metres * metres) + 0.08 * Double(user.age) - 7.4 - (user.male ? 10.8 : 0)
            + (excess < 1 ? excess : excess.squareRoot())
        return possibleFat.contains(fat) ? fat : nil
    }

    /// Everything else follows from the body fat, whether calculated or the scale's own.
    static func apply(to m: inout ScaleMeasurement, fat: Double, user: ScaleUser) {
        let lean = 100 - fat
        let muscle = 0.67 * lean + 0.005
        m.bodyFatPercent = fat
        m.fatFreeMassKg = m.weightKg * lean / 100
        m.musclePercent = muscle
        m.waterPercent = 0.726 * lean + 0.005
        m.boneKg = 4.0 / 7 * m.weightKg * muscle / 100 * (user.male ? 0.132 : 0.153)
            + (user.heightCm - 170) / 100 + 0.05
        m.visceralFat = visceralLevel(fat: fat, user: user)
        BodyLimits.removeImpossible(from: &m)
    }

    private static func visceralLevel(fat: Double, user: ScaleUser) -> Double? {
        let age = (18...120).contains(user.age) ? user.age : 18
        let band = age < 40 ? 0 : age < 60 ? 1 : 2
        let excess = fat - (user.male ? [21.0, 22, 24] : [34.0, 35, 36])[band]
        let level = excess / (excess > 0 ? 1.1 : user.male ? 1.4 : 1.8) + 9.5
        // The maker's scale runs from 1 to 30.
        return BodyLimits.possible(level, 1...30)
    }
}
