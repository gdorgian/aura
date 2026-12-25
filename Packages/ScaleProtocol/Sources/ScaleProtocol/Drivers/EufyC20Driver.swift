import Foundation

/// Eufy C20 (T9130). Weight, resistance and heart rate come spread over several broadcasts.
public struct EufyC20Driver: ScaleBroadcastDriver {
    public let id = "eufy-c20"
    public let displayName = "Eufy C20 (T9130)"

    private static let company: UInt16 = 0xBC64

    private var weightKg: Double?
    private var ohm: Double?
    private var heartRate: Int?
    /// The weight that the resistance and the heart rate belong to.
    private var bodyKg: Double?
    private var isDone = false

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        if ad.manufacturerData[Self.company] != nil { return true }
        let name = ad.name.uppercased()
        return name.hasPrefix("EUFY") && (name.contains("C20") || name.contains("T9130"))
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        // Units found by their name may carry another company id.
        guard !isDone, let record = ad.manufacturerData[Self.company] ?? BroadcastScaleRules.records(ad).first?.bytes,
              record.count >= 14, collect(record) else { return .ignored }
        guard weightKg != nil, ohm != nil, heartRate != nil, let reading = takeReading(user: user)
        else { return .measuring(liveKg: weightKg) }
        return .finished(reading)
    }

    /// Not every weigh-in has a heart rate, so waiting for all three values could last for ever.
    public mutating func flush(user: ScaleUser) -> ScaleMeasurement? {
        isDone ? nil : takeReading(user: user)
    }

    /// False when the record holds no value.
    private mutating func collect(_ record: [UInt8]) -> Bool {
        let flags = record[10]
        var found = false
        if flags & 0x01 != 0, let raw = ScaleBytes.u16le(record, 12),
           let kg = BodyLimits.possible(Double(raw) / 100, BodyLimits.weightKg) {
            // Another person has stepped on: what was measured on the last one is not theirs.
            if let bodyKg, abs(kg - bodyKg) > ScaleGuest.limitKg {
                (ohm, heartRate, self.bodyKg) = (nil, nil, nil)
            }
            weightKg = kg
            found = true
        }
        if flags & 0x40 != 0, let raw = ScaleBytes.u16le(record, 17), raw > 0 {
            ohm = ohm ?? Double(raw) / 10
            found = true
        }
        if flags & 0x80 != 0, record.count > 15, record[15] > 0 {
            heartRate = heartRate ?? Int(record[15])
            found = true
        }
        if bodyKg == nil, ohm != nil || heartRate != nil { bodyKg = weightKg }
        return found
    }

    private mutating func takeReading(user: ScaleUser) -> ScaleMeasurement? {
        guard let weightKg else { return nil }
        isDone = true
        var m = ScaleMeasurement(weightKg: weightKg)
        m.heartRate = heartRate
        if let ohm, BodyLimits.knowsBody(user) {
            m.resistanceOhm = ohm
            EufyC20Formula.apply(to: &m, ohm: ohm, user: user)
        }
        return m
    }
}

/// The maker's formulas, with the corrections of the protocol notes (section 3.4).
private enum EufyC20Formula {
    static func apply(to m: inout ScaleMeasurement, ohm r: Double, user: ScaleUser) {
        let w = m.weightKg, h = user.heightCm, a = Double(user.age), male = user.male
        let base = 9.058 * (h / 100) * (h / 100) + 0.32 * w + 12.226 - 0.0068 * r - 0.0542 * a
        let fat = bodyFat(base: base, w: w, h: h, age: user.age, male: male)
        guard (5.0...63.0).contains(fat) else { return }

        m.bodyFatPercent = fat
        m.fatFreeMassKg = w * (1 - fat / 100)
        let water = 0.7 * (100 - fat)
        m.waterPercent = water * (water < 50 ? 1.02 : 0.98)
        m.boneKg = bone(base: base, male: male)
        // Janssen et al., J Appl Physiol 2000;89:465-471.
        let muscleKg = 0.401 * h * h / r + (male ? 3.825 : 0) - 0.071 * a + 5.102
        let muscle = 100 * muscleKg / w
        m.musclePercent = BodyLimits.possible(muscle, 10...60)
        m.visceralFat = MiRenphoFormulas.Person(weightKg: w, ohm: r, user: user).flatMap(MiRenphoFormulas.visceralLevel)
        BodyLimits.removeImpossible(from: &m)
    }

    private static func bodyFat(base: Double, w: Double, h: Double, age: Int, male: Bool) -> Double {
        let taken: Double, factor: Double
        if male {
            taken = 0.8
            factor = w < 61 ? 0.98 : 1
        } else {
            taken = age <= 49 ? 9.25 : 7.25
            let tall = h > 160 ? 1.03 : 1
            factor = w > 60 ? 0.96 * tall : w < 50 ? 1.02 * tall : 1
        }
        return 100 * (1 - factor * (base - taken) / w)
    }

    private static func bone(base: Double, male: Bool) -> Double? {
        let raw = 0.05158 * base - (male ? 0.18016894 : 0.245691014)
        let bone = raw > 2.2 ? raw + 0.1 : raw - 0.1
        return bone <= (male ? 5.2 : 5.1) ? bone : nil
    }
}
