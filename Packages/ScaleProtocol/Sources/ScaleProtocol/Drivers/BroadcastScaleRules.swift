import Foundation

/// What the drivers that listen to advertisements have in common.
enum BroadcastScaleRules {
    static func offers(_ ad: ScaleAdvertisement, service short: String) -> Bool {
        ad.serviceUUIDs.contains { ScaleUUID.short($0) == short }
    }

    static func serviceData(_ ad: ScaleAdvertisement, _ short: String) -> [UInt8]? {
        ad.serviceData.keys.sorted().first { ScaleUUID.short($0) == short }.flatMap { ad.serviceData[$0] }
    }

    /// Manufacturer records in a fixed order: a dictionary's own order changes from run to run.
    static func records(_ ad: ScaleAdvertisement) -> [(company: UInt16, bytes: [UInt8])] {
        ad.manufacturerData.sorted { $0.key < $1.key }.map { (company: $0.key, bytes: $0.value) }
    }

    /// Up to 300 kg, from half a kilo: an empty or a broken scale is not a weigh-in.
    static let usualWeightKg = 0.5...300.0
}
