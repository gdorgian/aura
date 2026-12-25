import Foundation

/// The AAA002, AAA007, AAA013 and AAA07A scales. Weight only.
public struct AAAxDriver: ScaleBroadcastDriver {
    public let id = "aaax"
    public let displayName = "AAA-series scale"

    private static let names: Set<String> = ["AAA002", "AAA007", "AAA013", "AAA07A"]

    private var isDone = false

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        Self.names.contains(ad.name.trimmingCharacters(in: .whitespaces))
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        for (company, record) in BroadcastScaleRules.records(ad) {
            guard let plain = Self.unscramble(record, key: UInt8(company >> 8)) else { continue }
            switch plain[4] {
            case 0xAD: return weigh(plain)
            case 0xA6: return .measuring(liveKg: nil)
            default: return .ignored
            }
        }
        return .ignored
    }

    private mutating func weigh(_ plain: [UInt8]) -> ScaleBroadcastResult {
        guard let packed = ScaleBytes.u32be(plain, 0) else { return .ignored }
        let grams = packed & 0x3_FFFF
        let kg = grams > 0 ? Double(grams) / 1000 : nil
        guard let kg, packed >> 31 == 1, !isDone else { return .measuring(liveKg: kg) }
        isDone = true
        return .finished(ScaleMeasurement(weightKg: kg))
    }

    /// Bytes 6 to 11 in the clear, nil when their check is wrong.
    private static func unscramble(_ record: [UInt8], key: UInt8) -> [UInt8]? {
        guard record.count >= 12 else { return nil }
        let plain = record[6...11].map { $0 ^ key }
        return (plain[0...4].reduce(0, &+) ^ plain[5]) & 0x1F == 0 ? plain : nil
    }
}
