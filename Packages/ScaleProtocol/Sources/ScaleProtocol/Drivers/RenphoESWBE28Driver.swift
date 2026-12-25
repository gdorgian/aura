import Foundation

/// Renpho ES-WBE28, from the protocol notes. The scale wants the whole greeting before it reports a weight;
/// Aura takes nothing but that weight from it.
public struct RenphoESWBE28Driver: ScaleGattDriver {
    public let id = "renpho-es-wbe28"
    public let displayName = "RENPHO ES-WBE28"

    private let zone: TimeZone

    public init() { self.init(zone: .current) }

    init(zone: TimeZone) { self.zone = zone }

    /// Other Renpho scales use the same name with another protocol; they give themselves away by their service.
    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        guard ad.name.lowercased().contains("renpho-scale") else { return false }
        return !ad.serviceUUIDs.contains { ["FFE0", "FFF0"].contains($0.uppercased()) }
    }

    public func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        func listen(_ service: String, _ characteristic: String) -> ScaleGattCommand {
            .subscribe(service: service, characteristic: characteristic)
        }
        func write(_ service: String, _ characteristic: String, _ bytes: [UInt8]) -> ScaleGattCommand {
            .write(service: service, characteristic: characteristic, bytes: bytes, withResponse: true)
        }
        let user = context.user
        let height = ScaleNumber.whole(user.heightCm, in: 0...300)
        return ScaleGattOutput(commands: [
            listen("1805", "2A2B"), listen("181C", "2A9F"), listen("1805", "FFF1"), listen("181B", "FFE1"),
            write("1805", "2A2B", clockBytes(context.now)),
            // Two start commands of unknown meaning, each ending in the sum of the bytes before it.
            write("181B", "FFE2", [0x10, 0x01, 0x00, 0x11]),
            write("181B", "FFE2", [0x03, 0x00, 0x01, 0x04]),
            // Consent of the User Data Service for the scale's built-in user 170, code 9999.
            write("181C", "2A9F", [0x02, 0xAA, 0x0F, 0x27]),
            write("181C", "2A8C", [user.male ? 0 : 1]),
            write("181C", "2A8E", ScaleNumber.littleEndian16(height)),
            write("181C", "2A80", [UInt8(min(max(user.age, 0), 120))]),
            write("181C", "2AFF", [0x03, 0x00]),
            .read(service: "181B", characteristic: "2A9B"),
            listen("181D", "2A9D"), listen("181B", "2A9C"),
        ])
    }

    public func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        // Any other first byte means the weight has not settled.
        guard characteristic.uppercased() == "2A9D", bytes.first == 0x2E,
              let steps = ScaleBytes.u16le(bytes, 1),
              let kg = BodyLimits.possible(Double(steps) / 20, BodyLimits.weightKg) else { return ScaleGattOutput() }
        return ScaleGattOutput(measurements: [ScaleMeasurement(weightKg: kg)])
    }

    private func clockBytes(_ now: Date) -> [UInt8] {
        let t = WallClock(now, in: zone)
        return t.bytes + [t.weekdayFromMonday, 0, 0]
    }
}
