import Foundation

/// Yunmai Mini: weight and composition over a connection.
public struct YunmaiMiniDriver: ScaleGattDriver {
    public let id = "yunmai-mini"
    public let displayName = "Yunmai Mini"
    private var link: YunmaiLink

    public init() { self.init(newUserId: YunmaiLink.randomUserId) }

    init(newUserId: @escaping @Sendable () -> UInt16) { link = YunmaiLink(newUserId: newUserId) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ad.name == "YUNMAI-Scale-3"
            || ["YUNMAI-SIGNAL", "YUNMAI-ISM", "YUNMAI-ISC2P"].contains { ad.name.hasPrefix($0) }
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { link.start(context) }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        link.receive(characteristic, bytes, context) { frame, m in
            guard BodyLimits.knowsBody(context.user) else { return }
            let fat = frame.givesFat
                ? frame.fatPercent.flatMap { YunmaiFormula.possibleFat.contains($0) ? $0 : nil }
                : YunmaiFormula.bodyFat(kg: frame.weightKg, ohm: Double(frame.ohm), user: context.user)
            if let fat { YunmaiFormula.apply(to: &m, fat: fat, user: context.user) }
        }
    }
}

/// Yunmai SE: the same conversation, weight only.
public struct YunmaiSEDriver: ScaleGattDriver {
    public let id = "yunmai-se"
    public let displayName = "Yunmai SE"
    private var link: YunmaiLink

    public init() { self.init(newUserId: YunmaiLink.randomUserId) }

    init(newUserId: @escaping @Sendable () -> UInt16) { link = YunmaiLink(newUserId: newUserId) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { ad.name.hasPrefix("YUNMAI-ISSE") }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { link.start(context) }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        link.receive(characteristic, bytes, context) { _, _ in }
    }
}

/// The conversation of both models. It puts a profile on the scale, which the owner has agreed to in the catalogue
/// before a connection is made. It never declares itself finished: the app ends the run with a fresh reading.
struct YunmaiLink: Sendable {
    static let userIdKey = "yunmai/uid"
    /// 1980-01-01 UTC. An earlier time means that the scale's clock was never set.
    private static let earliestClock = 315_532_800
    private static let repeatSeconds: TimeInterval = 2

    static let randomUserId: @Sendable () -> UInt16 = {
        var generator = SystemRandomNumberGenerator()
        return UInt16.random(in: 1...UInt16.max, using: &generator)
    }

    private let newUserId: @Sendable () -> UInt16
    private var userId: UInt16?
    private var lastGiven: (reading: ScaleMeasurement, at: Date)?

    init(newUserId: @escaping @Sendable () -> UInt16) { self.newUserId = newUserId }

    mutating func start(_ context: ScaleGattContext) -> ScaleGattOutput {
        lastGiven = nil
        // The scale sends final frames only for ids it knows, and every new id takes up another profile on it.
        let known = context.saved[Self.userIdKey].flatMap(Self.savedUserId)
        let uid = known ?? max(1, newUserId())
        userId = uid
        return ScaleGattOutput(
            commands: [Self.write(Self.userCommand(uid, context.user)), Self.write(Self.clockCommand(context.now)),
                       .subscribe(service: "FFE0", characteristic: "FFE4"), Self.write(Self.command(0x13, [0]))],
            save: known == nil ? [Self.userIdKey: String(uid)] : [:])
    }

    mutating func receive(_ characteristic: String, _ bytes: [UInt8], _ context: ScaleGattContext,
                          compose: (YunmaiFrame, inout ScaleMeasurement) -> Void) -> ScaleGattOutput {
        guard ScaleUUID.short(characteristic) == "FFE4", let userId, let frame = YunmaiFrame(bytes),
              frame.userId == Int(userId) else { return ScaleGattOutput() }
        var m = ScaleMeasurement(weightKg: frame.weightKg)
        var at = context.now
        if frame.seconds >= Self.earliestClock {
            at = Date(timeIntervalSince1970: TimeInterval(frame.seconds))
            // The scale sends no stored weigh-ins, so with a date ahead it is the clock that is wrong.
            if !RecordTime.isTooFarAhead(at, now: context.now) { m.timestamp = at }
        }
        compose(frame, &m)

        if let lastGiven, abs(at.timeIntervalSince(lastGiven.at)) <= Self.repeatSeconds, Self.isSame(m, lastGiven.reading) {
            return ScaleGattOutput()
        }
        lastGiven = (m, at)
        return ScaleGattOutput(measurements: [m])
    }

    private static func isSame(_ a: ScaleMeasurement, _ b: ScaleMeasurement) -> Bool {
        let values: [KeyPath<ScaleMeasurement, Double?>] =
            [\.bodyFatPercent, \.waterPercent, \.musclePercent, \.boneKg, \.visceralFat]
        // A hair above 0.01, because two weights one step apart differ by a little more than that in binary.
        func close(_ x: Double, _ y: Double) -> Bool { abs(x - y) <= 0.010_001 }
        return close(a.weightKg, b.weightKg) && values.allSatisfy { close(a[keyPath: $0] ?? 0, b[keyPath: $0] ?? 0) }
    }

    private static func savedUserId(_ text: String) -> UInt16? {
        guard text.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
              let id = UInt16(text), id > 0 else { return nil }
        return id
    }

    // MARK: Commands

    private static func write(_ bytes: [UInt8]) -> ScaleGattCommand {
        .write(service: "FFE5", characteristic: "FFE9", bytes: bytes, withResponse: true)
    }

    /// 0D, total length, command, contents, and the exclusive-or of all but the first byte.
    private static func command(_ code: UInt8, _ contents: [UInt8]) -> [UInt8] {
        let body = [UInt8(contents.count + 4), code] + contents
        return [0x0D] + body + [body[...].reduce(0, ^)]
    }

    private static func userCommand(_ uid: UInt16, _ user: ScaleUser) -> [UInt8] {
        // The conversion is nil for what does not fit in a byte, and an unknown height is sent as 0.
        let height = UInt8(exactly: user.heightCm.rounded(.towardZero)) ?? 0
        let ordinaryActivity: UInt8 = 0
        return command(0x10, [0x01, 0, 0, UInt8(uid >> 8), UInt8(uid & 0xFF), height, user.male ? 1 : 2,
                              UInt8(clamping: user.age), 0x55, 0x5A, 0, 0, 1, ordinaryActivity])
    }

    private static func clockCommand(_ now: Date) -> [UInt8] {
        let seconds = UInt32(exactly: now.timeIntervalSince1970.rounded(.down)) ?? 0
        let time = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: seconds >> $0) }
        return command(0x11, time + [0, 0, 0, 0, 0])
    }
}

/// A final frame with a weight in it. The check byte is not tested: no real scale has confirmed how it is made.
struct YunmaiFrame {
    let userId: Int
    let seconds: Int
    let weightKg: Double
    let ohm: Int
    /// This firmware calculates the body fat itself, so the formula must not stand in for it.
    let givesFat: Bool
    let fatPercent: Double?

    init?(_ b: [UInt8]) {
        guard b.count >= 18, b[0] == 0x0D, b[3] == 2,
              let seconds = ScaleBytes.u32be(b, 5), let userId = ScaleBytes.u32be(b, 9),
              let weight = ScaleBytes.u16be(b, 13),
              let kg = BodyLimits.possible(Double(weight) / 100, BodyLimits.weightKg), let ohm = ScaleBytes.u16be(b, 15) else { return nil }
        self.seconds = seconds
        self.userId = userId
        self.ohm = ohm
        weightKg = kg
        givesFat = b[1] >= 0x1E
        fatPercent = givesFat ? ScaleBytes.u16be(b, 17).map { Double($0) / 100 } : nil
    }
}
