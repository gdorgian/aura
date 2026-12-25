import Foundation

/// Renpho ES-26BB-B and Elis Solar, from the protocol notes. After the start command the scale sends by
/// itself: the weigh-in as it runs, and the ones it stored while no phone was near.
public struct RenphoES26BBDriver: ScaleGattDriver {
    public let id = "renpho-es26bb"
    public let displayName = "RENPHO ES-26BB-B / Elis Solar"

    private static let service = "1A10", fromScale = "2A10", toScale = "2A11"
    private static let header: [UInt8] = [0x55, 0xAA]

    /// The scale can repeat its final frame.
    private var lastFinal: [UInt8] = []

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ["ES-26BB-B", "R-A012", "R-A020"].contains(ad.name.trimmingCharacters(in: .whitespaces).uppercased())
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        lastFinal = []
        return ScaleGattOutput(commands: [
            .subscribe(service: Self.service, characteristic: Self.fromScale),
            send(0x90, [0x01, 0x00, 0x00, 0x00]),
        ])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard characteristic.uppercased() == Self.fromScale, let (command, payload) = Self.open(bytes) else {
            return ScaleGattOutput()
        }
        switch command {
        case 0x14: return weighIn(payload, frame: bytes, context)
        case 0x15: return storedWeighIn(payload, context)
        default: return ScaleGattOutput()
        }
    }

    private mutating func weighIn(_ payload: [UInt8], frame: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let kg = weight(payload, at: 1), let ohm = ScaleBytes.u16be(payload, 5) else {
            return ScaleGattOutput()
        }
        guard payload[0] == 0x01 || payload[0] == 0x11 else { return ScaleGattOutput(liveKg: kg) }
        guard frame != lastFinal else { return ScaleGattOutput() }
        lastFinal = frame
        return ScaleGattOutput(measurements: [reading(kg, ohm: ohm, context.user)])
    }

    private func storedWeighIn(_ payload: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let ohm = ScaleBytes.u16be(payload, 4),
              let ageInSeconds = ScaleBytes.u32be(payload, 6) else { return ScaleGattOutput() }
        // Without this answer the scale is believed to send the record again.
        var out = ScaleGattOutput(commands: [send(0x95, [0x01])])
        if let kg = weight(payload, at: 0), Double(ageInSeconds) <= RecordTime.greatestAge {
            var stored = reading(kg, ohm: ohm, context.user)
            stored.timestamp = context.now.addingTimeInterval(-Double(ageInSeconds))
            out.measurements = [stored]
        }
        return out
    }

    private func weight(_ payload: [UInt8], at offset: Int) -> Double? {
        BodyLimits.possible(ScaleBytes.u32be(payload, offset).map { Double($0) / 100 }, BodyLimits.weightKg)
    }

    private func reading(_ kg: Double, ohm: Int, _ user: ScaleUser) -> ScaleMeasurement {
        var reading = ScaleMeasurement(weightKg: kg)
        if let person = MiRenphoFormulas.Person(weightKg: kg, ohm: Double(ohm), user: user) {
            reading.resistanceOhm = Double(ohm)
            MiRenphoFormulas.renphoES26BB(person).write(to: &reading)
        }
        return reading
    }

    // MARK: Frames

    /// Header, command, payload length (big-endian), payload, sum of everything before it.
    private static func open(_ frame: [UInt8]) -> (command: UInt8, payload: [UInt8])? {
        guard frame.count >= 6, Array(frame.prefix(2)) == header, let length = ScaleBytes.u16be(frame, 3),
              frame.count == length + 6, frame.last == frame.dropLast().reduce(0, &+) else { return nil }
        return (frame[2], Array(frame[5..<5 + length]))
    }

    private func send(_ command: UInt8, _ payload: [UInt8]) -> ScaleGattCommand {
        let body = Self.header + [command] + ScaleNumber.bigEndian16(payload.count) + payload
        return .write(service: Self.service, characteristic: Self.toScale,
                      bytes: body + [body.reduce(0, &+)], withResponse: true)
    }
}
