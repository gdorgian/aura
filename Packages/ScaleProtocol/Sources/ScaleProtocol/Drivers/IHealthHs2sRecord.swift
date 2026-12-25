import Foundation

/// The three scales that speak this protocol. Source: protocol notes, section 4.
enum IHealthHs2sModel: CaseIterable {
    case hs2s, hs2sPro, wyze

    /// Each UUID is 16 ASCII letters. The three of a model differ only in their first three.
    private var letters: String {
        switch self {
        case .hs2s: return ".jiuan.BFSV22"
        case .hs2sPro: return ".jiuan.HS2S02"
        case .wyze: return ".jiuan.BFSV21"
        }
    }

    var service: String { Self.uuid("com" + letters) }
    var notifications: String { Self.uuid("sed" + letters) }
    var writes: String { Self.uuid("rec" + letters) }

    private static func uuid(_ text: String) -> String {
        let digits = Array("0123456789ABCDEF")
        var result = ""
        for (index, byte) in text.utf8.enumerated() {
            if [4, 6, 8, 10].contains(index) { result.append("-") }
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 15)])
        }
        return result
    }

    /// The same in every unit of a model. The Wyze scale has one per unit, which its owner enters.
    private var modelKey: [UInt8]? {
        switch self {
        case .hs2s: return ScaleBytes.hex("2ee5cf42871cf69bd50104c82b80827a")
        case .hs2sPro: return ScaleBytes.hex("b3c9d23d155fce5e51e7c8a2fed48e89")
        case .wyze: return nil
        }
    }

    func sessionKey(seed: [UInt8], ownerKey: [UInt8]?) -> [UInt8]? {
        guard let modelKey else { return ownerKey }
        return Array(IHealthHs2sCipher.encrypt(seed, key: modelKey).prefix(16))
    }

    var sendsHeartRateFlag: Bool { self != .hs2s }
    var recordSize: Int { self == .wyze ? 35 : 56 }
}

/// One weigh-in as the scale files it.
struct IHealthHs2sRecord {
    /// Tells a repeated result from a new one, also when the scale's clock is not set.
    let identity: [UInt8]
    let measurement: ScaleMeasurement
    /// Seconds since 1970, or nil when the scale says its clock was not set.
    let time: Int?

    /// Nil when bytes are missing.
    init?(_ bytes: [UInt8], model: IHealthHs2sModel) {
        guard bytes.count >= model.recordSize else { return nil }
        let person = Self.personOffset(model)
        time = bytes[person + 7] == 1 ? ScaleBytes.u32be(bytes, person + 3) : nil
        identity = Array(time == nil ? bytes[0..<model.recordSize] : bytes[(person + 3)...(person + 6)])
        measurement = Self.measurement(bytes, model: model)
    }

    /// Sex, age, height and time start here. The Wyze scale sends two impedances fewer before them.
    private static func personOffset(_ model: IHealthHs2sModel) -> Int { model == .wyze ? 12 : 16 }

    /// Only for bytes of the full record size.
    private static func measurement(_ bytes: [UInt8], model: IHealthHs2sModel) -> ScaleMeasurement {
        func number(_ offset: Int) -> Int { Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) }
        let weight = Double(number(1)) / 100
        let age = Int(bytes[personOffset(model) + 1]), heightCm = Int(bytes[personOffset(model) + 2])
        var reading = ScaleMeasurement(weightKg: weight)
        // The scale worked the composition out for the height and age in this record.
        guard weight > 0, age > 0, heightCm > 0 else { return reading }
        let ohm = number(3)
        if ohm > 0 { reading.resistanceOhm = Double(ohm) }
        guard bytes[0] == 1 else { return reading }

        let body = model == .wyze ? 22 : 25
        let fat = Double(number(body)) / 10
        reading.musclePercent = 100 * Double(number(body + 2)) / 10 / weight
        reading.boneKg = Double(bytes[body + 4]) / 10
        reading.waterPercent = Double(number(body + 5)) / 10
        if model != .wyze { reading.visceralFat = Double(number(38)) / 10 }
        // Everything worked out from the body fat goes when that is impossible.
        if BodyLimits.fatPercent.contains(fat) {
            reading.bodyFatPercent = fat
            reading.fatFreeMassKg = weight * (100 - fat) / 100
            reading.basalMetabolismKcal = restingEnergy(weightKg: weight, fatPercent: fat)
            if model == .wyze {
                reading.visceralFat = visceralGrade(weightKg: weight, fatPercent: fat, heightCm: heightCm).map(Double.init)
            }
        }
        BodyLimits.removeImpossible(from: &reading)
        return reading
    }

    static func restingEnergy(weightKg: Double, fatPercent: Double) -> Double {
        370 + 21.6 * weightKg * (100 - fatPercent) / 100
    }

    /// The Wyze scale sends no visceral fat. Single precision and this order of steps are part of the formula:
    /// close to a half, double precision rounds the other way. A grade below 1 does not exist.
    static func visceralGrade(weightKg: Double, fatPercent: Double, heightCm: Int) -> Int? {
        guard heightCm > 0 else { return nil }
        let weight = Float(weightKg), fat = Float(fatPercent), height = Float(heightCm) / 100
        let bodyMassIndex = weight / (height * height)
        var grade = weight * (100 - fat)
        grade /= 100
        grade *= 0.142
        grade -= 11.218
        grade += 0.433 * bodyMassIndex
        let rounded = (grade + 0.5).rounded(.down)
        guard rounded >= 1, rounded <= 59 else { return nil }
        return Int(rounded)
    }
}

/// The answer to "send me my stored weigh-ins".
struct IHealthHs2sStoredRecords {
    private(set) var records: [IHealthHs2sRecord] = []
    private(set) var hasMore = false

    init(_ payload: [UInt8], model: IHealthHs2sModel) {
        guard payload.count >= 4 else { return }
        hasMore = payload[payload.count - 1] == 1
        let size = model.recordSize
        // The count is only believed as far as whole records really came.
        let count = min(Int(payload[2]), (payload.count - 4) / size)
        records = (0..<count).compactMap { IHealthHs2sRecord(Array(payload[(3 + $0 * size)..<(3 + ($0 + 1) * size)]), model: model) }
    }
}
