import Foundation

/// Etekcity Fit 8S: broadcasts weight and resistance in the open.
public struct EtekcityFit8SDriver: ScaleBroadcastDriver {
    public let id = "etekcity-fit8s"
    public let displayName = "Etekcity Fit 8S"

    private static let company: UInt16 = 0x06D0

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ad.manufacturerData[Self.company] != nil && BroadcastScaleRules.offers(ad, service: "FFD0")
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        guard let record = ad.manufacturerData[Self.company], record.count == 20 else { return .ignored }
        let kg = EtekcityWeight.kg(record, at: 10)
        guard let kg, record[15] == 1 else { return .measuring(liveKg: kg) }
        return .finished(EtekcityWeight.reading(kg: kg, ohm: ScaleBytes.u16le(record, 13), user: user))
    }
}

/// Etekcity ESF-551. It sends on its own once subscribed to; nothing is ever written to it.
public struct EtekcityESF551Driver: ScaleGattDriver {
    public let id = "etekcity-esf551"
    public let displayName = "Etekcity ESF-551"

    /// The resistance follows the settled weight within this time, or not at all: socks, or shoes.
    private static let resistanceWait: TimeInterval = 4

    /// Settled, but still without a resistance.
    private var heldKg: Double?

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ad.name.lowercased().hasPrefix("etekcity smart fitness scale")
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        heldKg = nil
        return ScaleGattOutput(commands: [.subscribe(service: "FFF0", characteristic: "FFF1")])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard ScaleUUID.short(characteristic) == "FFF1", bytes.count == 22,
              bytes[0] == 0xA5, bytes[1] == 0x02, bytes[3] == 0x10, bytes[4] == 0x00,
              bytes[6...9].elementsEqual([0x01, 0x61, 0xA1, 0x00]),
              let kg = EtekcityWeight.kg(bytes, at: 10) else { return ScaleGattOutput() }
        guard bytes[20] == 1 else { return ScaleGattOutput(liveKg: kg) }

        guard let ohm = ScaleBytes.u16le(bytes, 13), ohm > 0 else {
            // Asking again would push the wake-up back for as long as the scale repeats itself.
            let isFirst = heldKg == nil
            heldKg = kg
            return ScaleGattOutput(liveKg: kg, wakeAfter: isFirst ? Self.resistanceWait : nil)
        }
        heldKg = nil
        return ScaleGattOutput(measurements: [EtekcityWeight.reading(kg: kg, ohm: ohm, user: context.user)], finished: true)
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { giveHeldWeight() }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput { giveHeldWeight() }

    private mutating func giveHeldWeight() -> ScaleGattOutput {
        guard let kg = heldKg else { return ScaleGattOutput() }
        heldKg = nil
        return ScaleGattOutput(measurements: [ScaleMeasurement(weightKg: kg)], finished: true)
    }
}

private enum EtekcityWeight {
    /// Grams in three bytes, low byte first. Nil for an empty scale and for a damaged number.
    static func kg(_ bytes: [UInt8], at i: Int) -> Double? {
        guard i >= 0, i + 2 < bytes.count else { return nil }
        let grams = Int(bytes[i]) | Int(bytes[i + 1]) << 8 | Int(bytes[i + 2]) << 16
        return BodyLimits.possible(Double(grams) / 1000, BodyLimits.weightKg)
    }

    static func reading(kg: Double, ohm: Int?, user: ScaleUser) -> ScaleMeasurement {
        var m = ScaleMeasurement(weightKg: kg)
        if let ohm { StandardImpedance.apply(to: &m, resistance: Double(ohm), user: user) }
        return m
    }
}
