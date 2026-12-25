import Foundation

/// What a connected scale's driver can ask the Bluetooth runner to do. UUIDs are uppercase strings,
/// short form for 16-bit ones ("FFE1"), as `CBUUID.uuidString` prints them.
public enum ScaleGattCommand: Equatable, Sendable {
    case subscribe(service: String, characteristic: String)
    case write(service: String, characteristic: String, bytes: [UInt8], withResponse: Bool)
    case read(service: String, characteristic: String)
    case disconnect
}

/// Everything a driver gets from the app on each call. It holds no reference to Bluetooth, so a driver
/// runs in a plain `swift test`.
public struct ScaleGattContext: Equatable, Sendable {
    public var user: ScaleUser
    public var now: Date
    /// Characteristics the connected scale really has: drivers with variants choose from these.
    public var characteristics: Set<String>
    /// Values this driver saved earlier for this scale, such as a pairing code.
    public var saved: [String: String]

    public init(user: ScaleUser, now: Date = Date(), characteristics: Set<String> = [], saved: [String: String] = [:]) {
        self.user = user; self.now = now; self.characteristics = characteristics; self.saved = saved
    }
}

/// What a driver answers with. Commands run in order, one at a time.
public struct ScaleGattOutput: Equatable, Sendable {
    public var commands: [ScaleGattCommand]
    /// Finished weigh-ins, oldest first. Stored ones carry their own `timestamp`.
    public var measurements: [ScaleMeasurement]
    public var liveKg: Double?
    /// Calls `timerFired` once after this many seconds, replacing any earlier request.
    public var wakeAfter: TimeInterval?
    public var save: [String: String]
    /// Nothing more will come: the runner disconnects after the commands above.
    public var finished: Bool
    /// The scale wants a user profile and the owner has not answered whether Aura may store one on it. Nothing more is
    /// written to it. Ask the owner, save "true" under `ScaleCatalogEntry.allowProfileKey`, and connect again.
    public var needsProfileAnswer: Bool

    public init(commands: [ScaleGattCommand] = [], measurements: [ScaleMeasurement] = [], liveKg: Double? = nil,
                wakeAfter: TimeInterval? = nil, save: [String: String] = [:], finished: Bool = false, needsProfileAnswer: Bool = false) {
        self.commands = commands; self.measurements = measurements; self.liveKg = liveKg
        self.wakeAfter = wakeAfter; self.save = save; self.finished = finished
        self.needsProfileAnswer = needsProfileAnswer
    }
}

/// A scale Aura has to connect to. A value type with no I/O: the runner feeds it events and performs what it returns.
public protocol ScaleGattDriver: Sendable {
    /// Stable across releases: what the owner's choice is stored as.
    var id: String { get }
    var displayName: String { get }
    func matches(_ ad: ScaleAdvertisement) -> Bool
    /// Services are discovered and the link is ready.
    mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput
    /// A notification, or the answer to a read.
    mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput
    mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput
    /// Called with the advertisement that led to this connection, before `connected`.
    mutating func prepare(advertisement ad: ScaleAdvertisement)
    /// The link dropped. Scales that hang up on their own finish here.
    mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput
}

public extension ScaleGattDriver {
    mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { ScaleGattOutput() }
    mutating func prepare(advertisement ad: ScaleAdvertisement) {}
    mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput { ScaleGattOutput() }
}

/// Reads and writes of multi-byte values. Reads return nil past the end, so a short frame can't crash a driver.
public enum ScaleBytes {
    public static func u16le(_ b: [UInt8], _ i: Int) -> Int? {
        guard i >= 0, i + 1 < b.count else { return nil }
        return Int(b[i]) | Int(b[i + 1]) << 8
    }

    public static func u16be(_ b: [UInt8], _ i: Int) -> Int? {
        guard i >= 0, i + 1 < b.count else { return nil }
        return Int(b[i]) << 8 | Int(b[i + 1])
    }

    public static func u32le(_ b: [UInt8], _ i: Int) -> Int? {
        guard i >= 0, i + 3 < b.count else { return nil }
        return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
    }

    public static func u32be(_ b: [UInt8], _ i: Int) -> Int? {
        guard i >= 0, i + 3 < b.count else { return nil }
        return Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
    }

    public static func hex(_ text: String) -> [UInt8] {
        let digits = Array(text.filter { !$0.isWhitespace })
        return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
    }
}
