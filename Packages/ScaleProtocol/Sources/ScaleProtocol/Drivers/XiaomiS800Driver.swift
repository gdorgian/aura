import Foundation

/// Xiaomi S800 and S200: encrypted broadcasts that carry the final weight only.
public struct XiaomiS800Driver: ScaleBroadcastDriver {
    public let id = "xiaomi-s800"
    public let displayName = "Xiaomi S800 / S200"

    private enum Model { case s800, s200 }

    private static let names = ["MIJIA SCALE S800", "MS116", "SCALE S200", "MJTZC02YM"]
    private static let possibleKg = 10.0...250.0
    /// The S200 repeats its last weigh-in for long. One older than this when it is first heard was not taken
    /// just now, and may be anybody's.
    private static let freshSeconds: TimeInterval = 120

    private let key: [UInt8]?
    private let now: @Sendable () -> Date
    /// The address a frame opened with, or the one given from outside.
    private var provenAddress: [UInt8]?
    /// From an idle frame, which anybody's scale can send: tried, never trusted.
    private var candidateAddress: [UInt8]?
    private var lastStamp: Int?
    private var isDone = false

    public init() { self.init(bindKeyHex: nil) }

    public init(bindKeyHex: String?) {
        self.init(bindKeyHex: bindKeyHex, address: nil, lastStamp: nil)
    }

    init(bindKeyHex: String?, address: String?, lastStamp: Int?, now: @escaping @Sendable () -> Date = { Date() }) {
        key = bindKeyHex.flatMap { XiaomiS400Frame.bindKey(hex: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        provenAddress = address.flatMap { XiaomiBeaconSeal.address(text: $0) }
        self.lastStamp = lastStamp
        self.now = now
    }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        let name = ad.name.uppercased()
        if Self.names.contains(where: { name.contains($0) }) { return true }
        // Some of them have no name.
        return BroadcastScaleRules.serviceData(ad, "FE95").flatMap(Self.model) != nil
    }

    public mutating func handle(_ ad: ScaleAdvertisement, user: ScaleUser) -> ScaleBroadcastResult {
        guard !isDone, let key, let data = BroadcastScaleRules.serviceData(ad, "FE95"),
              let model = Self.model(data), let frame = Frame(data) else { return .ignored }
        guard frame.isEncrypted else {
            candidateAddress = frame.address ?? candidateAddress
            return .ignored
        }
        // A frame that does not open is a neighbour's, or this owner's key is wrong. Either way it must not hold
        // the app on this device.
        guard let object = open(frame, data, key: key) else { return .ignored }
        guard let content = Self.weighIn(object) else { return .measuring(liveKg: nil) }

        switch model {
        case .s800: return finish(hundredths: ScaleBytes.u16le(content, 7))
        case .s200:
            guard let stamp = ScaleBytes.u32le(content, 5) else { return .measuring(liveKg: nil) }
            guard stamp != lastStamp else { return .ignored }
            // Nor does a time ahead tell when it was taken. Once such a one or an old one has been heard, another
            // time is a new weigh-in, however wrong the scale's clock is.
            if lastStamp == nil, now().timeIntervalSince(RecordTime.date(stamp)) > Self.freshSeconds
                || RecordTime.isTooFarAhead(stamp, now: now()) {
                lastStamp = stamp
                return .ignored
            }
            let result = finish(hundredths: ScaleBytes.u32le(content, 1))
            if isDone { lastStamp = stamp }
            return result
        }
    }

    private mutating func finish(hundredths: Int?) -> ScaleBroadcastResult {
        guard let hundredths, Self.possibleKg.contains(Double(hundredths) / 100) else { return .measuring(liveKg: nil) }
        isDone = true
        return .finished(ScaleMeasurement(weightKg: Double(hundredths) / 100))
    }

    private mutating func open(_ frame: Frame, _ data: [UInt8], key: [UInt8]) -> [UInt8]? {
        for address in [frame.address, provenAddress, candidateAddress].compactMap({ $0 }) {
            if let object = XiaomiBeaconSeal.open(data, body: frame.body, address: address, key: key) {
                provenAddress = address
                return object
            }
        }
        return nil
    }

    /// The bytes of a weigh-in object (id 0x4E16), nil for any other object.
    private static func weighIn(_ object: [UInt8]) -> [UInt8]? {
        guard object.count >= 3, object[0] == 0x16, object[1] == 0x4E else { return nil }
        let length = Int(object[2])
        guard length >= 9, object.count >= 3 + length else { return nil }
        return Array(object[3..<3 + length])
    }

    private static func model(_ data: [UInt8]) -> Model? {
        guard data.count >= 4 else { return nil }
        switch ScaleBytes.u16le(data, 2) {
        case 0x51E2: return .s800
        case 0x45C9, 0x4C04, 0x4DCB: return .s200
        default: return nil
        }
    }

    /// The unencrypted head of a MiBeacon frame.
    private struct Frame {
        let isEncrypted: Bool
        let address: [UInt8]?
        /// Where the object starts.
        let body: Int

        init?(_ data: [UInt8]) {
            guard data.count >= 5 else { return nil }
            let control = data[0]
            isEncrypted = control & 0x08 != 0
            var next = 5
            if control & 0x10 != 0 {
                guard data.count >= next + 6 else { return nil }
                address = Array(data[next..<next + 6].reversed())
                next += 6
            } else {
                address = nil
            }
            if control & 0x20 != 0 {
                guard data.count > next else { return nil }
                next += data[next] & 0x20 != 0 ? 2 : 1
            }
            body = next
        }
    }
}
