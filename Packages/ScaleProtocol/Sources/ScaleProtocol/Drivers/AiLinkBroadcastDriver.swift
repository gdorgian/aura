import Foundation

/// AiLink (eLink) body-fat scales, sold under many brands.
public struct AiLinkBroadcastDriver: ScaleBroadcastDriver {
    public let id = "ailink"
    public let displayName = "AiLink Body Fat Scale"

    private static let possibleKg = 1.0...300.0

    private var isDone = false

    public init() {}

    /// Many other products carry the maker's default name, so the record has to prove itself.
    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        BroadcastScaleRules.offers(ad, service: "F0A0") && Self.values(in: ad) != nil
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        guard !isDone, let values = Self.values(in: ad) else { return .ignored }
        guard values.isComplete else { return .measuring(liveKg: values.weightKg) }
        guard let kg = values.weightKg, Self.possibleKg.contains(kg) else { return .measuring(liveKg: nil) }
        isDone = true
        var m = ScaleMeasurement(weightKg: kg)
        // Only here: in earlier frames the field still holds the last weigh-in's resistance, maybe somebody else's.
        StandardImpedance.apply(to: &m, resistance: Double(values.ohm), user: user)
        return .finished(m)
    }

    private static func values(in ad: ScaleAdvertisement) -> AiLinkValues? {
        for (company, bytes) in BroadcastScaleRules.records(ad) {
            if let values = AiLinkValues(company: company, record: bytes) { return values }
        }
        return nil
    }
}

private struct AiLinkValues {
    let isComplete: Bool
    /// Nil when it is not a plain weight in kg above 0.
    let weightKg: Double?
    let ohm: Int

    init?(company: UInt16, record: [UInt8]) {
        guard record.count >= 18, record[8...17].reduce(0, &+) == record[7] else { return nil }
        let plain = Self.decrypt(Array(record[8...15]), product: record[0], company: company)
        // A one-byte sum also passes for one foreign record in 256; the status sorts most of those out.
        guard plain[1] <= 4 || plain[1] == 0xFF,
              let raw = ScaleBytes.u16be(plain, 3), let ohm = ScaleBytes.u16be(plain, 5) else { return nil }
        isComplete = plain[1] == 0xFF
        self.ohm = ohm
        let isKg = plain[2] >> 3 & 7 == 0, isNegative = raw & 0x8000 != 0
        let divisor = [1.0, 10, 100, 1000][Int(plain[2] >> 1 & 3)]
        weightKg = isKg && !isNegative && raw > 0 ? Double(raw) / divisor : nil
    }

    /// TEA (Wheeler and Needham, 1994), one block. The key has the product's own numbers in it.
    private static func decrypt(_ block: [UInt8], product: UInt8, company: UInt16) -> [UInt8] {
        let k0 = 0x4149_3000 + UInt32(product)
        let k1 = 0x4C32_7900 + UInt32(company >> 8)
        let k2 = 0x3178_3100 + UInt32(company & 0xFF)
        let k3: UInt32 = 0x306C_6531
        let delta: UInt32 = 0x9E37_79B9
        var left = UInt32(truncatingIfNeeded: ScaleBytes.u32le(block, 0) ?? 0)
        var right = UInt32(truncatingIfNeeded: ScaleBytes.u32le(block, 4) ?? 0)
        var sum = delta &* 32
        for _ in 0..<32 {
            right = right &- (((left << 4) &+ k2) ^ (left &+ sum) ^ ((left >> 5) &+ k3))
            left = left &- (((right << 4) &+ k0) ^ (right &+ sum) ^ ((right >> 5) &+ k1))
            sum = sum &- delta
        }
        return [left, right].flatMap { half in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: half >> $0) } }
    }
}
