import Foundation

/// Weight Gurus 0376, from the protocol notes. The scale speaks first: it hands out a password when it is
/// being paired and afterwards asks for proof of it. It works out the composition itself, with the profile of
/// the user slot chosen on the scale. Numbers are in the medical formats of IEEE 11073-20601.
public struct WeightGurusA3Driver: ScaleGattDriver {
    public let id = "weightgurus-a3"
    public let displayName = "Weight Gurus Smart Scale 0376"

    private static let service = "0D005750-C36B-11E3-9C1A-0800200C9A66"
    private static let events = "8A82", weights = "8A24", compositions = "8A22", commands = "8A81"
    private static let passwordKey = "weightgurus/password", slotKey = "weightgurus/slot"
    private static let slots = 1...8
    private static let nameLength = 18
    private static let pairingLimit: TimeInterval = 15, compositionWait: TimeInterval = 5
    /// 1 January 2010, the start of the scale's clock.
    private static let epoch = 1_262_304_000

    private let zone: TimeZone
    private let slotName: String
    private let fixedAccountNumber: Int?

    private var password: [UInt8]?
    private var slot: Int?
    /// Set while the scale is being paired: when this side gives up.
    private var pairingEnds: Date?
    private var accountNumber = 0
    private var freeSlots: Set<Int> = []
    private var choseSlot = false, sentProfile = false, sentSetupComplete = false
    /// A weight whose composition is still to come.
    private var waiting: ScaleMeasurement?
    private var timesGiven: Set<Int> = []

    public init() { self.init(zone: .current) }

    init(zone: TimeZone, slotName: String = "Aura", accountNumber: Int? = nil) {
        self.zone = zone
        self.slotName = slotName
        fixedAccountNumber = accountNumber
    }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { ad.name.hasPrefix("00376B") || ad.name.hasPrefix("10376B") }

    // MARK: Conversation

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        self = Self(zone: zone, slotName: slotName, accountNumber: fixedAccountNumber)
        accountNumber = fixedAccountNumber ?? Int.random(in: 1...2_147_483_646)
        password = context.saved[Self.passwordKey].flatMap { HexText.bytes($0, count: 4) }
        slot = ScaleNumber.saved(context.saved[Self.slotKey], in: Self.slots)
        let found = Set(context.characteristics.map { $0.uppercased() })
        let information = (3...9).map { "2A2\($0)" }.filter(found.contains)
        return ScaleGattOutput(commands:
            [Self.events, Self.weights, Self.compositions].map { .subscribe(service: Self.service, characteristic: $0) }
                + information.map { .read(service: "180A", characteristic: $0) })
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        switch characteristic.uppercased() {
        case Self.events: return event(bytes, context)
        case Self.weights: return weight(bytes, context)
        case Self.compositions: return composition(bytes, context)
        default: return ScaleGattOutput()
        }
    }

    /// The app has one wake-up for two purposes, so each one looks after both.
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        var out = ScaleGattOutput(measurements: giveWaiting())
        guard let pairingEnds else { return out }
        let left = min(pairingEnds.timeIntervalSince(context.now), Self.pairingLimit)
        if left > 0.01 {
            out.wakeAfter = left
        } else {
            self.pairingEnds = nil
            out.commands = [.disconnect]
            out.finished = true
        }
        return out
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        pairingEnds = nil
        return ScaleGattOutput(measurements: giveWaiting())
    }

    private mutating func event(_ b: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        switch b.first {
        case 0xA0 where b.count >= 5: return newPassword(Array(b[1..<5]), context)
        case 0xA1 where b.count >= 5: return challenge(Array(b[1..<5]), context)
        case 0x83 where b.count >= 2 + Self.nameLength: return slotState(Int(b[1]), name: b[2..<2 + Self.nameLength], context)
        case 0xC0 where pairingEnds != nil: return ScaleGattOutput(commands: setupComplete())
        default: return ScaleGattOutput()
        }
    }

    private mutating func newPassword(_ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        password = bytes
        pairingEnds = context.now.addingTimeInterval(Self.pairingLimit)
        return ScaleGattOutput(commands: [write([0x21] + ScaleNumber.littleEndian32(accountNumber))], wakeAfter: Self.pairingLimit,
                               save: [Self.passwordKey: HexText.lower(bytes)])
    }

    private mutating func challenge(_ challenge: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let password else { return ScaleGattOutput(commands: [.disconnect], finished: true) }
        // The proof goes first: the scale is believed to ignore anything before it.
        var out = ScaleGattOutput(commands: [write([0x20] + zip(password, challenge).map { $0 ^ $1 })])
        guard pairingEnds == nil else { return out }
        out.commands.append(clock(context.now))
        if let slot, !sentProfile { out.commands.append(profile(slot, context.user)) }
        return out
    }

    /// One message per slot, the last one for slot 8. A slot is taken over only when this phone's saved number
    /// says so. A name does not decide it, not even our own ("Aura", or "Noop" from earlier versions): it
    /// could belong to someone else in the family who uses this app too.
    private mutating func slotState(_ number: Int, name: ArraySlice<UInt8>, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard pairingEnds != nil, !choseSlot, Self.slots.contains(number) else { return ScaleGattOutput() }
        if name.allSatisfy({ $0 == 0x00 || $0 == 0x20 }) { freeSlots.insert(number) } else { freeSlots.remove(number) }
        guard number == Self.slots.upperBound else { return ScaleGattOutput() }
        choseSlot = true
        guard let chosen = slot ?? freeSlots.min() else {
            pairingEnds = nil
            return ScaleGattOutput(commands: [.disconnect], finished: true)
        }
        slot = chosen
        let commands = [write([0x03, UInt8(chosen)] + nameBytes), profile(chosen, context.user), clock(context.now)]
        return ScaleGattOutput(commands: commands + setupComplete(), save: [Self.slotKey: String(chosen)])
    }

    // MARK: Weigh-ins

    private mutating func weight(_ b: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard b.count >= 5 else { return ScaleGattOutput() }
        var out = ScaleGattOutput(measurements: giveWaiting())
        guard let frame = WeightGurusA3Weight(b), BodyLimits.weightKg.contains(frame.kg), isWearers(frame.user) else { return out }
        var reading = ScaleMeasurement(weightKg: frame.kg)
        if BodyLimits.knowsBody(context.user) { reading.resistanceOhm = frame.ohm }
        if let clock = frame.clock {
            let time = unixSeconds(clock)
            guard !RecordTime.isTooFarAhead(time, now: context.now) else { return out }
            reading.timestamp = RecordTime.date(time)
        }
        if frame.compositionFollows, reading.timestamp != nil {
            waiting = reading
            out.wakeAfter = Self.compositionWait
        } else {
            out.measurements += giveOnce(reading)
        }
        return out
    }

    private mutating func composition(_ b: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let waiting, let clock = ScaleBytes.u32le(b, 1) else { return ScaleGattOutput() }
        guard waiting.timestamp == RecordTime.date(unixSeconds(clock)) else {
            return ScaleGattOutput(measurements: giveWaiting())
        }
        let frame = WeightGurusA3Composition(b)
        guard isWearers(frame.user) else {
            // The same weigh-in, so its weight is someone else's too.
            self.waiting = nil
            return ScaleGattOutput()
        }
        // Without a real height and age the scale worked with a made-up profile.
        if BodyLimits.knowsBody(context.user) { self.waiting = frame.added(to: waiting) }
        // When the message was cut off, the rest may still come: the wake-up gives the reading then.
        return frame.isWhole ? ScaleGattOutput(measurements: giveWaiting()) : ScaleGattOutput()
    }

    /// The scale is shared and names the slot it weighed for. Without a slot of our own, or without a name
    /// in the message, there is nothing to compare.
    private func isWearers(_ user: Int?) -> Bool {
        guard let slot, let user, Self.slots.contains(user) else { return true }
        return user == slot
    }

    private mutating func giveWaiting() -> [ScaleMeasurement] {
        guard let reading = waiting else { return [] }
        waiting = nil
        return giveOnce(reading)
    }

    private mutating func giveOnce(_ reading: ScaleMeasurement) -> [ScaleMeasurement] {
        guard let time = reading.timestamp else { return [reading] }
        return timesGiven.insert(ScaleNumber.whole(time.timeIntervalSince1970)).inserted ? [reading] : []
    }

    // MARK: Commands

    private func write(_ bytes: [UInt8]) -> ScaleGattCommand {
        .write(service: Self.service, characteristic: Self.commands, bytes: bytes, withResponse: true)
    }

    private mutating func setupComplete() -> [ScaleGattCommand] {
        guard !sentSetupComplete else { return [] }
        sentSetupComplete = true
        return [write([0x22])]
    }

    private func clock(_ now: Date) -> ScaleGattCommand {
        let nearestSecond = ScaleNumber.whole(now.timeIntervalSince1970.rounded())
        return write([0x02] + ScaleNumber.littleEndian32(nearestSecond - Self.epoch + zone.secondsFromGMT(for: now)))
    }

    private mutating func profile(_ slot: Int, _ user: ScaleUser) -> ScaleGattCommand {
        sentProfile = true
        // Metres with exponent -3. The mantissa has 12 bits with sign, so 204 cm is the most that fits.
        let height = ScaleNumber.whole(user.heightCm, in: 1...204) * 10 | 0xD000
        return write([0x51, 0x17, UInt8(slot), user.male ? 1 : 2, UInt8(clamping: user.age)] + ScaleNumber.littleEndian16(height) + [0])
    }

    private var nameBytes: [UInt8] {
        let printable = slotName.prefix(Self.nameLength).map { character -> UInt8 in
            guard let ascii = character.asciiValue, (0x20...0x7E).contains(ascii) else { return 0x20 }
            return ascii
        }
        return printable + Array(repeating: 0x20, count: Self.nameLength - printable.count)
    }

    // MARK: Values

    /// The scale counts seconds on the local clock, in a signed number.
    private func unixSeconds(_ clock: Int) -> Int {
        let asIfUTC = Int(Int32(truncatingIfNeeded: clock)) + Self.epoch
        return asIfUTC - WallClock.offset(of: zone, at: asIfUTC)
    }
}

/// A weight message: flags, weight, then each part whose flag is set.
private struct WeightGurusA3Weight {
    let kg: Double
    private(set) var clock: Int?, ohm: Double?, user: Int?
    private(set) var compositionFollows = false

    /// Nil when there is no weight, or when the message ends inside its time or resistance.
    init?(_ b: [UInt8]) {
        guard let flags = b.first, let kg = WeightGurusA3Number.long(b, 1), kg > 0 else { return nil }
        self.kg = kg
        var next = 5
        if flags & 0x01 != 0 {
            guard let value = ScaleBytes.u32le(b, next) else { return nil }
            clock = value
            next += 4
        }
        // Believed to be the difference to an earlier weight.
        if flags & 0x02 != 0 { next += 4 }
        if flags & 0x04 != 0 {
            guard next + 4 <= b.count else { return nil }
            ohm = WeightGurusA3Number.long(b, next).flatMap { $0 > 0 ? $0 : nil }
            next += 4
        }
        if flags & 0x08 != 0 {
            user = next < b.count ? Int(b[next]) : nil
            next += 1
        }
        if flags & 0x10 != 0, next < b.count { compositionFollows = b[next] & 0x10 != 0 }
    }
}

/// A composition message: flags, time, then each part whose flag is set.
private struct WeightGurusA3Composition {
    private(set) var user: Int?
    private var kcal: Double?, fat: Double?, water: Double?, visceral: Double?, muscle: Double?, bonePercent: Double?
    /// False when the message ended before all announced parts were there.
    private(set) var isWhole = true

    init(_ b: [UInt8]) {
        let flags = b.first ?? 0
        var next = 5
        func part(_ flag: UInt8, _ size: Int, _ read: (Int) -> Void) -> Bool {
            guard flags & flag != 0 else { return true }
            guard next + size <= b.count else { return false }
            read(next)
            next += size
            return true
        }
        // The first missing part ends it: what comes after cannot be there either.
        isWhole = part(0x01, 1) { user = Int(b[$0]) }
            && part(0x02, 2) { kcal = ScaleBytes.u16le(b, $0).map(Double.init) }
            && part(0x04, 2) { fat = WeightGurusA3Number.short(b, $0) }
            && part(0x08, 2) { water = WeightGurusA3Number.short(b, $0) }
            && part(0x10, 2) { visceral = WeightGurusA3Number.short(b, $0) }
            && part(0x20, 2) { muscle = WeightGurusA3Number.short(b, $0) }
            && part(0x40, 2) { bonePercent = WeightGurusA3Number.short(b, $0) }
    }

    /// Only values a living person can have.
    func added(to reading: ScaleMeasurement) -> ScaleMeasurement {
        var reading = reading
        reading.basalMetabolismKcal = kcal
        reading.bodyFatPercent = fat
        reading.waterPercent = water
        reading.visceralFat = visceral
        reading.musclePercent = muscle
        reading.boneKg = bonePercent.map { $0 * reading.weightKg / 100 }
        BodyLimits.removeImpossible(from: &reading)
        return reading
    }
}

/// IEEE 11073 numbers: a signed mantissa and a signed power of ten. Nil for the reserved values, which mean
/// "not a number", "infinite" and the like.
private enum WeightGurusA3Number {
    static func long(_ b: [UInt8], _ i: Int) -> Double? {
        guard let raw = ScaleBytes.u32le(b, i) else { return nil }
        let mantissa = raw & 0xFFFFFF, exponent = Int(Int8(truncatingIfNeeded: raw >> 24))
        return value(mantissa, signBit: 0x800000, exponent)
    }

    static func short(_ b: [UInt8], _ i: Int) -> Double? {
        guard let raw = ScaleBytes.u16le(b, i) else { return nil }
        let exponent = raw >> 12
        return value(raw & 0xFFF, signBit: 0x800, exponent > 7 ? exponent - 16 : exponent)
    }

    private static func value(_ mantissa: Int, signBit: Int, _ exponent: Int) -> Double? {
        // The five reserved values lie around the point where the sign changes.
        if exponent == 0, (signBit - 2...signBit + 2).contains(mantissa) { return nil }
        let signed = mantissa >= signBit ? mantissa - 2 * signBit : mantissa
        let power = pow(10, Double(abs(exponent)))
        // Dividing by a whole power keeps 268 × 10⁻¹ at 26.8.
        return exponent < 0 ? Double(signed) / power : Double(signed) * power
    }
}
