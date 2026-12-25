import Foundation

/// Hume Health Dara 2.0. Source: protocol notes, section 5.
///
/// The scale sends its live weight until the impedance is read, then a final frame, which it repeats.
public struct HumeDara2Driver: ScaleGattDriver {
    public let id = "hume-dara2"
    public let displayName = "Hume Health Dara 2.0"

    private static let service = "FFF0"
    private static let writes = "FFF1"
    private static let notifications = "FFF4"
    /// Outside this range the impedance is not used at all, in tenths of an ohm.
    private static let usableTenthsOfOhm = 3000...9000

    private var isDone = false

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool { ad.name.lowercased() == "dara 2.0" }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        isDone = false
        return ScaleGattOutput(commands: [
            .write(service: Self.service, characteristic: Self.writes,
                   bytes: Self.profile(context.user), withResponse: true),
            .subscribe(service: Self.service, characteristic: Self.notifications),
        ])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard !isDone, characteristic.uppercased() == Self.notifications, let frame = HumeDara2Frame(bytes) else {
            return ScaleGattOutput()
        }
        guard BodyLimits.weightKg.contains(frame.weightKg) else { return ScaleGattOutput() }
        guard frame.isFinal else { return ScaleGattOutput(liveKg: frame.weightKg) }
        isDone = true
        return ScaleGattOutput(measurements: [Self.reading(frame, user: context.user)], finished: true)
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        isDone = true
        return ScaleGattOutput()
    }

    private static func reading(_ frame: HumeDara2Frame, user: ScaleUser) -> ScaleMeasurement {
        var reading = ScaleMeasurement(weightKg: frame.weightKg)
        guard BodyLimits.knowsBody(user), usableTenthsOfOhm.contains(frame.tenthsOfOhm) else { return reading }
        let ohm = Double(frame.tenthsOfOhm) / 10
        reading.resistanceOhm = ohm
        return StandardImpedance.reading(weightKg: frame.weightKg, ohm: ohm, user: user) ?? reading
    }

    static func profile(_ user: ScaleUser) -> [UInt8] {
        let height = ScaleNumber.whole(user.heightCm + 0.5, in: 0...255)
        let age = min(max(user.age, 0), 255)
        let kilograms: UInt8 = 0x01, activity: UInt8 = 0x00
        let content: [UInt8] = [0x01, user.male ? 1 : 0, activity, UInt8(height), UInt8(age), kilograms]
        return [0xFE] + content + [content.reduce(0, ^)]
    }
}

/// The scale's only message: 11 bytes, closed by the XOR of the ten before.
private struct HumeDara2Frame {
    let tenthsOfOhm: Int
    let weightKg: Double
    let isFinal: Bool

    init?(_ bytes: [UInt8]) {
        guard bytes.count == 11, bytes[0] == 0xCF, bytes.reduce(0, ^) == 0,
              let impedance = ScaleBytes.u16le(bytes, 1), let weight = ScaleBytes.u16le(bytes, 3) else { return nil }
        tenthsOfOhm = impedance
        weightKg = Double(weight) / 100
        // Impedance and the three bytes after the weight stay 0 while the scale is still measuring.
        isFinal = impedance != 0 || bytes[5...7].contains { $0 != 0 }
    }
}
