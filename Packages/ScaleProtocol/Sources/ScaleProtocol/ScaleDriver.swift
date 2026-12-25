import Foundation

/// Who is standing on the scale. Formulas and some scales' handshakes need this.
public struct ScaleUser: Equatable, Sendable {
    public let age: Int
    public let male: Bool
    public let heightCm: Double
    public init(age: Int, male: Bool, heightCm: Double) {
        self.age = age; self.male = male; self.heightCm = heightCm
    }
}

/// One finished weigh-in from any scale. Nil means this scale doesn't give that value.
public struct ScaleMeasurement: Equatable, Sendable {
    public var weightKg: Double
    public var resistanceOhm: Double?
    public var heartRate: Int?
    public var bodyFatPercent: Double?
    public var waterPercent: Double?
    public var musclePercent: Double?
    public var boneKg: Double?
    public var basalMetabolismKcal: Double?
    public var fatFreeMassKg: Double?
    public var visceralFat: Double?
    /// When a stored weigh-in was taken. Nil means just now.
    public var timestamp: Date?

    public init(weightKg: Double) { self.weightKg = weightKg }
}

/// What one advertisement carried, in the shape CoreBluetooth hands it over. iOS hides real Bluetooth
/// addresses, so a driver can never depend on the advertiser's address.
public struct ScaleAdvertisement: Equatable, Sendable {
    public var name: String
    /// Company id → bytes after it, little-endian id as on the air.
    public var manufacturerData: [UInt16: [UInt8]]
    public var serviceData: [String: [UInt8]]
    public var serviceUUIDs: [String]

    public init(name: String = "", manufacturerData: [UInt16: [UInt8]] = [:],
                serviceData: [String: [UInt8]] = [:], serviceUUIDs: [String] = []) {
        self.name = name; self.manufacturerData = manufacturerData
        self.serviceData = serviceData; self.serviceUUIDs = serviceUUIDs
    }

    /// CoreBluetooth gives one manufacturer blob: the company id is its first two bytes.
    public init(name: String?, rawManufacturerData: [UInt8]?, serviceData: [String: [UInt8]], serviceUUIDs: [String]) {
        var data: [UInt16: [UInt8]] = [:]
        if let raw = rawManufacturerData, raw.count >= 2 {
            data[UInt16(raw[0]) | UInt16(raw[1]) << 8] = Array(raw[2...])
        }
        self.init(name: name ?? "", manufacturerData: data, serviceData: serviceData, serviceUUIDs: serviceUUIDs)
    }
}

public enum ScaleBroadcastResult: Equatable, Sendable {
    /// Not this scale's frame.
    case ignored
    /// This scale, still measuring. Carries the live weight when the frame has one.
    case measuring(liveKg: Double?)
    case finished(ScaleMeasurement)
}

/// A scale that only broadcasts: Aura listens and never connects.
public protocol ScaleBroadcastDriver: Sendable {
    /// Stable across releases: what the owner's choice is stored as.
    var id: String { get }
    var displayName: String { get }
    /// True when this advertisement looks like this model, for finding it in Settings.
    func matches(_ ad: ScaleAdvertisement) -> Bool
    mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult
    /// The scale went quiet: a reading still incomplete, if any, as it stands.
    mutating func flush(user: ScaleUser) -> ScaleMeasurement?
}

public extension ScaleBroadcastDriver {
    mutating func flush(user: ScaleUser) -> ScaleMeasurement? { nil }
}
