import Foundation

/// The encrypted part of a Xiaomi MiBeacon version 5 frame, the same for the S400, S800 and S200 (protocol notes).
enum XiaomiBeaconSeal {
    /// `frame` starts at the frame control bytes; `body` is where its encrypted object starts. The last seven bytes
    /// are the extended counter and the tag. Nil unless the tag proves that this address and key belong to it.
    static func open(_ frame: [UInt8], body: Int, address: [UInt8], key: [UInt8]) -> [UInt8]? {
        let objectEnd = frame.count - 7
        guard address.count == 6, key.count == 16, body >= 5, objectEnd >= body else { return nil }
        let counter = Array(frame[objectEnd..<objectEnd + 3])
        let nonce = Array(address.reversed()) + frame[2...4] + counter
        return AESCCM.open(ciphertext: Array(frame[body..<objectEnd]), tag: Array(frame[(objectEnd + 3)...]),
                           nonce: nonce, aad: [0x11], key: key)
    }

    /// A Bluetooth address as printed, with or without colons.
    static func address(text: String) -> [UInt8]? {
        HexText.bytes(text.filter { $0 != ":" }, count: 6)
    }
}

/// What one encrypted frame of the S400 held. A weigh-in comes as two frames, one for each band.
public struct XiaomiS400Packet: Equatable, Sendable {
    public var weightKg: Double?
    public var heartRate: Int?
    /// About 50 kHz.
    public var lowOhm: Double?
    /// About 250 kHz.
    public var highOhm: Double?

    public init(weightKg: Double? = nil, heartRate: Int? = nil, lowOhm: Double? = nil, highOhm: Double? = nil) {
        self.weightKg = weightKg; self.heartRate = heartRate; self.lowOhm = lowOhm; self.highOhm = highOhm
    }
}

/// Reads the service data (FE95) of the Xiaomi Body Composition Scale S400.
public enum XiaomiS400Frame {
    /// The bind key from the owner's Xiaomi account: exactly 32 hex digits.
    public static func bindKey(hex: String) -> [UInt8]? {
        HexText.bytes(hex, count: 16)
    }

    /// The scale's address, in printed order. The scale sends it in the open while idle, and the encrypted frames
    /// cannot be opened without it; iOS does not show it.
    public static func macFromPlainFrame(_ data: [UInt8]) -> [UInt8]? {
        guard data.count == 11, data[2] == 0xD5, data[3] == 0x3B else { return nil }
        return Array(data[5...].reversed())
    }

    /// Nil unless the tag is right and the object is a weigh-in. The caller has checked the product id.
    public static func decode(_ frame: [UInt8], mac: [UInt8], key: [UInt8]) -> XiaomiS400Packet? {
        var bare = frame
        if frame.count == 26, frame[0] == 0x95, frame[1] == 0xFE { bare.removeFirst(2) }
        guard bare.count == 24, let object = XiaomiBeaconSeal.open(bare, body: 5, address: mac, key: key),
              object.count == 12, object[0] == 0x16, object[1] == 0x6E, object[2] == 9,
              let packed = ScaleBytes.u32le(object, 4)
        else { return nil }
        return unpack(packed)
    }

    private static func unpack(_ packed: Int) -> XiaomiS400Packet {
        let weight = packed & 0x7FF
        let heart = packed >> 11 & 0x7F
        let tenthsOhm = packed >> 18 & 0x3FFF
        let ohm = tenthsOhm > 0 ? Double(tenthsOhm) / 10 : nil
        // A frame without a weight is the second one, of the high band.
        guard weight > 0 else { return XiaomiS400Packet(highOhm: ohm) }
        return XiaomiS400Packet(weightKg: Double(weight) / 10,
                                heartRate: (1...126).contains(heart) ? heart + 50 : nil, lowOhm: ohm)
    }
}

/// Joins the two frames of a weigh-in and gives each weigh-in once, although the scale repeats its frames.
public struct XiaomiS400Session: Sendable {
    public struct Reading: Equatable, Sendable {
        public var weightKg: Double
        public var lowOhm: Double?
        public var highOhm: Double?
        public var heartRate: Int?

        public init(weightKg: Double, lowOhm: Double?, highOhm: Double?, heartRate: Int?) {
            self.weightKg = weightKg; self.lowOhm = lowOhm; self.highOhm = highOhm; self.heartRate = heartRate
        }
    }

    /// Both for how long a weigh-in may wait for its other band and for how long an equal one counts as a repeat.
    private static let window: TimeInterval = 10
    private static let sameWeightKg = 0.05
    private static let sameOhm = 1.0

    private struct Collection: Sendable {
        var since: TimeInterval
        var values = XiaomiS400Packet()

        mutating func add(_ packet: XiaomiS400Packet) {
            values.weightKg = packet.weightKg ?? values.weightKg
            values.heartRate = packet.heartRate ?? values.heartRate
            values.lowOhm = packet.lowOhm ?? values.lowOhm
            values.highOhm = packet.highOhm ?? values.highOhm
        }

        var reading: Reading? {
            values.weightKg.map {
                Reading(weightKg: $0, lowOhm: values.lowOhm, highOhm: values.highOhm, heartRate: values.heartRate)
            }
        }

        var isWhole: Bool { values.weightKg != nil && values.lowOhm != nil && values.highOhm != nil }
    }

    private var held: Collection?
    private var given: (reading: Reading, at: TimeInterval)?

    public init() {}

    public mutating func ingest(_ packet: XiaomiS400Packet, at now: TimeInterval) -> Reading? {
        if isLeftOver(packet, at: now) { return nil }
        var collection = held ?? Collection(since: now)
        // A phone's clock can be set back; waiting would then never end.
        if now < collection.since { collection.since = now }
        let isLate = now - collection.since >= Self.window

        if isLate, packet.weightKg == nil, collection.values.weightKg != nil {
            // This late resistance may be somebody else's: what is held is complete without it.
            return complete(collection, at: now)
        }
        if belongsToSomebodyElse(packet, than: collection.values, isLate: isLate) {
            collection = Collection(since: now)
        }
        collection.add(packet)
        if collection.isWhole || (now - collection.since >= Self.window && collection.values.weightKg != nil) {
            return complete(collection, at: now)
        }
        held = collection
        return nil
    }

    /// The scale went quiet: the weigh-in as it stands. This does not count for the repeat rule.
    public mutating func flush() -> Reading? {
        defer { held = nil }
        return held?.reading
    }

    /// The first frame carries weight, heart rate and low band together, so with a new weight none of the held
    /// values can be this person's, however fresh they are.
    private func belongsToSomebodyElse(_ packet: XiaomiS400Packet, than values: XiaomiS400Packet, isLate: Bool) -> Bool {
        guard let before = values.weightKg else { return isLate }
        guard let weight = packet.weightKg else { return false }
        return abs(weight - before) >= Self.sameWeightKg
    }

    /// The scale repeats the second frame after a finished weigh-in. Held on its own, it would join the weight of
    /// whoever steps on next.
    private func isLeftOver(_ packet: XiaomiS400Packet, at now: TimeInterval) -> Bool {
        guard held == nil, packet.weightKg == nil, let given, abs(now - given.at) < Self.window else { return false }
        return packet.highOhm == given.reading.highOhm
    }

    private mutating func complete(_ collection: Collection, at now: TimeInterval) -> Reading? {
        held = nil
        guard let reading = collection.reading else { return nil }
        if let given, abs(now - given.at) < Self.window,
           abs(given.reading.weightKg - reading.weightKg) < Self.sameWeightKg,
           abs((given.reading.lowOhm ?? 0) - (reading.lowOhm ?? 0)) < Self.sameOhm {
            return nil
        }
        given = (reading, now)
        return reading
    }
}
