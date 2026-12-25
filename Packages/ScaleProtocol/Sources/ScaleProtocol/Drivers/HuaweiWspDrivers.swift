import Foundation

// The five catalogue entries of the WSP family. They differ in the name they look for and in the model they start with.
// The session does the work. All facts about it come from the protocol notes for the family.

/// Huawei Scale 3. The only model whose live record is the reading.
public struct HuaweiScale3Driver: ScaleGattDriver {
    public let id = "huawei-scale-3"
    public var displayName: String { session.model.displayName }
    private var session: HuaweiWspSession

    public init() { self.init(random: nil) }
    init(random: HuaweiWspRandom?) { session = HuaweiWspSession(model: .scale3, random: random) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiWspModel.recognise(ad) == .scale3 }
    public mutating func prepare(advertisement ad: ScaleAdvertisement) { session.prepare(ad) }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.wakeUp(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}

/// Huawei Scale 3 Pro.
public struct HuaweiScale3ProDriver: ScaleGattDriver {
    public let id = "huawei-scale-3-pro"
    public var displayName: String { session.model.displayName }
    private var session: HuaweiWspSession

    public init() { self.init(random: nil) }
    init(random: HuaweiWspRandom?) { session = HuaweiWspSession(model: .scale3Pro, random: random) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiWspModel.recognise(ad) == .scale3Pro }
    public mutating func prepare(advertisement ad: ScaleAdvertisement) { session.prepare(ad) }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.wakeUp(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}

/// Huawei Scale 2 Pro.
public struct HuaweiScale2ProDriver: ScaleGattDriver {
    public let id = "huawei-scale-2-pro"
    public var displayName: String { session.model.displayName }
    private var session: HuaweiWspSession

    public init() { self.init(random: nil) }
    init(random: HuaweiWspRandom?) { session = HuaweiWspSession(model: .scale2Pro, random: random) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiWspModel.recognise(ad) == .scale2Pro }
    public mutating func prepare(advertisement ad: ScaleAdvertisement) { session.prepare(ad) }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.wakeUp(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}

/// Honor Scale 2.
public struct HonorScale2Driver: ScaleGattDriver {
    public let id = "honor-scale-2"
    public var displayName: String { session.model.displayName }
    private var session: HuaweiWspSession

    public init() { self.init(random: nil) }
    init(random: HuaweiWspRandom?) { session = HuaweiWspSession(model: .honorScale2, random: random) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiWspModel.recognise(ad) == .honorScale2 }
    public mutating func prepare(advertisement ad: ScaleAdvertisement) { session.prepare(ad) }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.wakeUp(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}

/// Other scales of the WSP family. The scale names its model during the session.
public struct HuaweiHagridGenericDriver: ScaleGattDriver {
    public let id = "huawei-hagrid-wsp"
    public var displayName: String { session.model.displayName }
    private var session: HuaweiWspSession

    public init() { self.init(random: nil) }
    init(random: HuaweiWspRandom?) { session = HuaweiWspSession(model: .general, random: random) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiWspModel.recognise(ad) == .general }
    public mutating func prepare(advertisement ad: ScaleAdvertisement) { session.prepare(ad) }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.wakeUp(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}
