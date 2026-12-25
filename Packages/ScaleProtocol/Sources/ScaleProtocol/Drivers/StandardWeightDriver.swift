import Foundation

/// Any scale with the Bluetooth SIG weight, body composition or user data service.
public struct StandardWeightDriver: ScaleGattDriver {
    public let id = "standard-weight"
    public let displayName = "Bluetooth Standard Weight Profile"

    var session: StandardScaleSession

    public init(profile: ScaleUserProfile? = nil) {
        session = StandardScaleSession(profile: profile)
    }

    public var pendingInteraction: ScaleUserInteraction? { session.question }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ad.serviceUUIDs.contains { ["181D", "181B", "181C"].contains(ScaleUUID.short($0)) }
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.connected(context) }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.received(characteristic: characteristic, bytes: bytes, context).output
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.endWeighIn(context) }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput { session.endWeighIn(context) }

    /// Nil registers a new user on the scale.
    public mutating func chooseUser(slot: Int?, _ context: ScaleGattContext) -> ScaleGattOutput {
        session.chooseUser(slot: slot, context)
    }
}
