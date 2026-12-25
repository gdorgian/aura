import Foundation

/// Scale Up: it puts its own data where the company id belongs. Weight only.
public struct ScaleUpDriver: ScaleBroadcastDriver {
    public let id = "scaleup"
    public let displayName = "Scale Up"

    private enum State: UInt8 { case moving = 0xD0, settled = 0xE0 }

    /// Below this high byte are nearly all real company ids. The weight there would be under 40.96 kg.
    private static let leastHighByte: UInt16 = 0x10

    private var isGiven = false

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        if ad.name.trimmingCharacters(in: .whitespaces).uppercased() == "DA" { return true }
        return ad.manufacturerData.keys.contains { Self.state($0) != nil && $0 >> 8 >= Self.leastHighByte }
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        for (company, record) in BroadcastScaleRules.records(ad) {
            guard let state = Self.state(company), record.count >= 9 else { continue }
            if state == .moving { isGiven = false }
            let kg = Double(Int(company >> 8) << 8 | Int(record[0])) / 100
            guard BroadcastScaleRules.usualWeightKg.contains(kg) else { return .ignored }
            guard state == .settled, !isGiven else { return .measuring(liveKg: kg) }
            isGiven = true
            return .finished(ScaleMeasurement(weightKg: kg))
        }
        return .ignored
    }

    private static func state(_ company: UInt16) -> State? { State(rawValue: UInt8(company & 0xFF)) }
}
