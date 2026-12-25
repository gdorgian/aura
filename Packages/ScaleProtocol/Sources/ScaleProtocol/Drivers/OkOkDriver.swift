import Foundation

/// OKOK (Chipsea) broadcast boards, sold under many brands. The company id tells which of four boards it is.
public struct OkOkDriver: ScaleBroadcastDriver {
    public let id = "okok"
    public let displayName = "OKOK scale"

    /// Equal weights in a row that count as settled on a board that does not say so itself.
    private static let framesToSettle = 3
    private static let heaviestKg = 300.0

    private var isDone = false
    private var liveKg: Double?
    private var equalFrames = 0

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        guard let (board, _) = Self.record(in: ad) else { return false }
        // Some scales that need a connection share the ids, so an unknown name is refused.
        let name = ad.name
        return name == "ADV" || name == "Chipsea-BLE" || (board == .c0 && name.isEmpty)
            || ["yoda0", "yoda1"].contains { name.lowercased().hasPrefix($0) }
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        guard !isDone, let (board, bytes) = Self.record(in: ad), let frame = OkOkFrame(board, bytes),
              frame.weightKg <= Self.heaviestKg else { return .ignored }
        guard frame.weightKg > 0 else {
            equalFrames = 0
            return .ignored
        }
        switch frame.isFinal {
        case false?: return .ignored
        case true?: break
        case nil:
            equalFrames = frame.weightKg == liveKg ? equalFrames + 1 : 1
            liveKg = frame.weightKg
            if equalFrames < Self.framesToSettle { return .measuring(liveKg: frame.weightKg) }
        }
        isDone = true
        return .finished(Self.reading(frame, board, user))
    }

    public mutating func flush(user: ScaleUser) -> ScaleMeasurement? {
        guard !isDone, let liveKg else { return nil }
        isDone = true
        return ScaleMeasurement(weightKg: liveKg)
    }

    private static func reading(_ frame: OkOkFrame, _ board: OkOkBoard, _ user: ScaleUser) -> ScaleMeasurement {
        var m = ScaleMeasurement(weightKg: frame.weightKg)
        // The maker gives no range for the resistance.
        guard let ohm = frame.ohm, StandardImpedance.bodyRange.contains(ohm), BodyLimits.knowsBody(user) else { return m }
        switch board {
        case .ca20: m.resistanceOhm = ohm
        case .c0 where user.age > 5:
            m.resistanceOhm = ohm
            OkOkFormula.apply(to: &m, ohm: ohm, user: user)
        default: break
        }
        return m
    }

    private static func record(in ad: ScaleAdvertisement) -> (OkOkBoard, [UInt8])? {
        for (company, bytes) in BroadcastScaleRules.records(ad) {
            if let board = OkOkBoard(company: company) { return (board, bytes) }
        }
        return nil
    }
}

private enum OkOkBoard {
    case ca20, ca11, f0ff, c0

    init?(company: UInt16) {
        switch company {
        case 0x20CA: self = .ca20
        case 0x11CA: self = .ca11
        case 0xF0FF: self = .f0ff
        // The high byte belongs to the board's own data.
        case _ where company & 0xFF == 0xC0: self = .c0
        default: return nil
        }
    }
}

private struct OkOkFrame {
    var weightKg: Double
    var ohm: Double?
    /// Nil when the board has no known sign for it.
    var isFinal: Bool?

    init?(_ board: OkOkBoard, _ b: [UInt8]) {
        switch board {
        case .ca20:
            guard b.count == 19, b[0...11].reduce(0x20, ^) == b[12],
                  let raw = ScaleBytes.u16be(b, 8) else { return nil }
            weightKg = Double(raw) / (b[6] & 0x04 != 0 ? 100 : 10)
            ohm = Self.tenthsOhm(b, 10)
            isFinal = b[6] & 0x01 != 0
        case .ca11:
            guard b.count == 23, b[0...15].reduce(0xCA ^ 0x11, ^) == b[16],
                  let raw = ScaleBytes.u16be(b, 3) else { return nil }
            weightKg = Self.kilograms(raw, attributes: b[9])
        case .f0ff:
            guard b.count >= 4, let raw = ScaleBytes.u16le(b, 2) else { return nil }
            weightKg = Double(raw) / 10
        case .c0:
            guard b.count >= 13, let raw = ScaleBytes.u16be(b, 0) else { return nil }
            weightKg = Self.kilograms(raw, attributes: b[6])
            ohm = Self.tenthsOhm(b, 2)
            isFinal = b[6] & 0x01 != 0
        }
    }

    private static func tenthsOhm(_ b: [UInt8], _ i: Int) -> Double? {
        ScaleBytes.u16be(b, i).flatMap { $0 > 0 ? Double($0) / 10 : nil }
    }

    /// The weight comes in the unit that the display shows.
    private static func kilograms(_ raw: Int, attributes: UInt8) -> Double {
        let divisor = [10.0, 1, 100, 10][Int(attributes >> 1 & 3)]
        let value = Double(raw) / divisor
        switch attributes >> 3 & 3 {
        case 0: return value
        case 1: return value / 2
        case 2: return value * ScaleUnit.kgPerPound
        default: return Double(raw >> 8) * ScaleUnit.kgPerStone + Double(raw & 0xFF) / divisor * ScaleUnit.kgPerPound
        }
    }
}

/// The board maker's formulas, with the corrections of the protocol notes (section 3.3). The maker holds each value
/// to limits. A value beyond them is left empty here, with what is worked out from it.
private enum OkOkFormula {
    static func apply(to m: inout ScaleMeasurement, ohm r: Double, user: ScaleUser) {
        let w = m.weightKg, h = user.heightCm, a = Double(user.age), men = user.male

        let fatKg = men ? 0.6216 * w - 0.3315 * h + 0.0183 * a + 0.0085 * r + 22.554
                        : 0.7509 * w - 0.3332 * h + 0.0196 * a + 0.0072 * r + 22.7193
        if let fat = BodyLimits.possible(100 * fatKg / w, 5...45) {
            m.bodyFatPercent = fat
            m.fatFreeMassKg = w * (1 - fat / 100)
            let lean = men ? 0.3894 * w + 0.2867 * h - 0.0408 * a - 0.01235 * r - 15.7665
                           : 0.1934 * w + 0.3186 * h - 0.0206 * a - 0.0132 * r - 16.4556
            m.boneKg = BodyLimits.possible(lean, 20...70).flatMap { BodyLimits.possible(w - fatKg - $0, 1...4) }
        }

        let muscleKg = 0.1745 * w + 0.2573 * h - 0.0161 * a - 0.017 * r - 20.2165 + (men ? 2.4269 : 0)
        m.musclePercent = BodyLimits.possible(muscleKg, 20...70).map { 100 * $0 / w }

        // The maker has no formula for these two below 18 years.
        if user.age >= 18 {
            let waterKg = men ? 0.3758 * w + 0.0939 * h - 0.0032 * a - 0.006925 * r + 0.097
                              : 0.2973 * w + 0.0877 * h - 0.0128 * a - 0.00603 * r + 0.5175
            m.waterPercent = BodyLimits.possible(100 * waterKg / w, 20...85)
            let visceral = men ? 0.42 * w - 0.2675 * h + 0.1462 * a + 0.0123 * r + 13.9871
                               : 0.2628 * w - 0.1651 * h + 0.0649 * a + 0.0024 * r + 12.3445
            m.visceralFat = BodyLimits.possible(visceral, 1...60)
        }

        // Harris and Benedict, 1919, with rounded numbers.
        m.basalMetabolismKcal = men ? 66 + 13.7 * w + 5 * h - 6.8 * a : 655 + 9.6 * w + 1.8 * h - 4.7 * a
        BodyLimits.removeImpossible(from: &m)
    }
}
