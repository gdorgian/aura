import Foundation

/// 1byone "new" scale, from the protocol notes. One request carries the clock, the wearer and the last
/// weigh-in; everything after that comes from the scale by itself.
public struct OneByoneNewDriver: ScaleGattDriver {
    public let id = "1byone-new"
    public let displayName = "1byone (new)"

    private static let service = "FFB0", fromScale = "FFB2", toScale = "FFB1"
    private static let header: [UInt8] = [0xAB, 0x2A]
    private static let weightKey = "1byone-new.lastKg", leanKey = "1byone-new.lastLbm"

    /// The weight comes first, the resistance that completes it in a later message.
    private var waitingKg: Double?

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool { ad.name.lowercased() == "1byone scale" }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        waitingKg = nil
        return ScaleGattOutput(commands: [
            .subscribe(service: Self.service, characteristic: Self.fromScale),
            .write(service: Self.service, characteristic: Self.toScale, bytes: request(context), withResponse: true),
        ])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard characteristic.uppercased() == Self.fromScale, bytes.count >= 20, Array(bytes.prefix(2)) == Self.header else {
            return ScaleGattOutput()
        }
        switch bytes[2] {
        case 0x80:
            waitingKg = weight(bytes, at: 3)
            return ScaleGattOutput(liveKg: waitingKg)
        case 0x01:
            return endOfWeighIn(bytes, context)
        case 0x00 where bytes[7] == 0x80:
            return storedWeighIn(bytes, context)
        default:
            return ScaleGattOutput()
        }
    }

    private mutating func endOfWeighIn(_ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let kg = waitingKg, let ohm = ScaleBytes.u16be(bytes, 4) else { return ScaleGattOutput() }
        waitingKg = nil
        var out = ScaleGattOutput(measurements: [reading(kg, ohm: ohm, context.user)])
        // The two saved values belong to one complete weigh-in: the next request finds the resistance back from them.
        if let person = MiRenphoFormulas.Person(weightKg: kg, ohm: Double(ohm), user: context.user) {
            out.save = [Self.weightKey: String(kg), Self.leanKey: String(MiRenphoFormulas.leanEstimate(person))]
        }
        return out
    }

    private func storedWeighIn(_ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let time = ScaleBytes.u32be(bytes, 3), let kg = weight(bytes, at: 8), let ohm = ScaleBytes.u16be(bytes, 15),
              !RecordTime.isTooFarAhead(time, now: context.now) else { return ScaleGattOutput() }
        var stored = reading(kg, ohm: ohm, context.user)
        stored.timestamp = RecordTime.date(time)
        return ScaleGattOutput(measurements: [stored])
    }

    private func reading(_ kg: Double, ohm: Int, _ user: ScaleUser) -> ScaleMeasurement {
        var reading = ScaleMeasurement(weightKg: kg)
        if let person = MiRenphoFormulas.Person(weightKg: kg, ohm: Double(ohm), user: user) {
            reading.resistanceOhm = Double(ohm)
            MiRenphoFormulas.oneByoneNew(person).write(to: &reading)
        }
        return reading
    }

    /// Grams in the low 18 of 24 bits; the high ones mean something else. Nil for 0.
    private func weight(_ b: [UInt8], at i: Int) -> Double? {
        let grams = (Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2])) & 0x3FFFF
        return grams > 0 ? Double(grams) / 1000 : nil
    }

    // MARK: Request

    private func request(_ context: ScaleGattContext) -> [UInt8] {
        let user = context.user
        let last = lastWeighIn(context)
        let height = UInt8(ScaleNumber.whole(user.heightCm.rounded(), in: 0...255))
        let age = UInt8(min(max(user.age, 0), 127))
        var bytes = Self.header
        bytes += ScaleNumber.bigEndian32(ScaleNumber.whole(context.now.timeIntervalSince1970.rounded(.down)))
        bytes += [0, /* kilograms */ 0, /* one user */ 1, height]
        bytes += ScaleNumber.bigEndian16(last.hundredthsKg)
        bytes += [user.male ? 0x80 | age : age]
        bytes += ScaleNumber.littleEndian16(last.ohm)
        bytes += [0, 0, 0, 0xD7]
        // The scale leaves the high byte of the resistance out of its check sum.
        bytes.append(bytes[2...].reduce(0, &+) &- bytes[14])
        return bytes
    }

    private func lastWeighIn(_ context: ScaleGattContext) -> (hundredthsKg: Int, ohm: Int) {
        guard let kg = context.saved[Self.weightKey].flatMap(Double.init), kg > 0, kg <= 655 else { return (0, 0) }
        let hundredths = ScaleNumber.whole((kg * 10).rounded()) * 10
        guard BodyLimits.knowsBody(context.user),
              let lean = context.saved[Self.leanKey].flatMap(Double.init), lean.isFinite else { return (hundredths, 0) }
        let ohm = MiRenphoFormulas.ohm(lean: lean, weightKg: kg, user: context.user).rounded()
        // A resistance that does not fit its field comes from values that do not belong together.
        return (hundredths, (1...65_535).contains(ohm) ? Int(ohm) : 0)
    }
}
