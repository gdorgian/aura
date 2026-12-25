import Foundation

/// QN scales that only broadcast, also sold as Renpho and others. Weight only.
public struct QNBroadcastDriver: ScaleBroadcastDriver {
    public let id = "qn-broadcast"
    public let displayName = "QN Scale (Broadcast)"

    private static let company: UInt16 = 0xFFFF

    private var isDone = false

    public init() {}

    /// Not by name: the same names are on models that have to be connected to.
    public func matches(_ ad: ScaleAdvertisement) -> Bool { Self.record(in: ad) != nil }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        guard !isDone, let record = Self.record(in: ad), record.count >= 19, let hundredths = ScaleBytes.u16le(record, 17)
        else { return .ignored }
        let kg = Double(hundredths) / 100
        guard BroadcastScaleRules.usualWeightKg.contains(kg) else { return .ignored }
        guard Self.isSettled(record) else { return .measuring(liveKg: kg) }
        isDone = true
        return .finished(ScaleMeasurement(weightKg: kg))
    }

    private static func record(in ad: ScaleAdvertisement) -> [UInt8]? {
        guard let record = ad.manufacturerData[company], record.starts(with: [0xAA, 0xBB]) else { return nil }
        return record
    }

    /// The FT-26R family uses another bit, which means nothing on the other models.
    private static func isSettled(_ record: [UInt8]) -> Bool {
        let isFT26R = record.count >= 22 && Array(record[19...21]) == [0x51, 0x0E, 0x03]
        return record[15] & (isFT26R ? 0x21 : 0x20) != 0
    }
}
