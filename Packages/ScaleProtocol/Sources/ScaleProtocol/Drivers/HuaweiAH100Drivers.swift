import Foundation

/// Huawei AH100. All bytes and offsets come from the protocol notes for the AH100 and CH100.
public struct HuaweiAH100Driver: ScaleGattDriver {
    public let id = "huawei-ah100"
    public let displayName = "Huawei AH100"
    private var session = HuaweiAHSession()

    public init() {}
    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiAHName.model(ad.name) == "AH100" }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}

/// Huawei CH100: another name on the same protocol.
public struct HuaweiCH100Driver: ScaleGattDriver {
    public let id = "huawei-ch100"
    public let displayName = "Huawei CH100"
    private var session = HuaweiAHSession()

    public init() {}
    public func matches(_ ad: ScaleAdvertisement) -> Bool { HuaweiAHName.model(ad.name) == "CH100" }
    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.start(context) }
    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.receive(characteristic, bytes, context)
    }
}

enum HuaweiAHName {
    /// The advertised name without the maker's prefix and without what follows the model. The whole part has to be the
    /// model: `CH100S` is another product with another protocol.
    static func model(_ name: String) -> String {
        var rest = name.filter { $0 != "\0" }.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for maker in ["HUAWEI ", "HONOR "] where rest.hasPrefix(maker) {
            rest = String(rest.dropFirst(maker.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return String(rest.prefix { $0 != "-" && $0 != "_" && $0 != " " })
    }
}

enum HuaweiAHCommand: UInt8 {
    case unit = 0x02, clock = 0x08, profile = 0x09, nextStored = 0x0B, version = 0x0C, gotWeighIn = 0x13
    case login = 0x24, register = 0x25
}

/// Everything that follows from the scale's address and the wearer's slot on it.
struct HuaweiAHCipher: Sendable {
    static let firstBlock: [UInt8] = [0x4E, 0xF7, 0x64, 0x32, 0x2F, 0xDA, 0x76, 0x32,
                                      0x12, 0x3D, 0xEB, 0x87, 0x90, 0xFE, 0xA2, 0x19]
    let address: [UInt8]
    let token: [UInt8]
    let key: [UInt8]
    private let aes: AES128

    init?(address: [UInt8], slot: UInt8) {
        guard address.count == 6 else { return nil }
        // The sixth byte makes the XOR of all seven zero (protocol notes, "Token").
        let token = [0x11, 0x22, 0x33, 0x44, 0x55, 0x11 ^ slot, slot]
        let key = Self.scramble(token, address) + [0x2A, 0x98, 0x0F, 0xDE, 0x34, 0x56, 0x73, 0x21, 0x56]
        guard let aes = AES128(key: key) else { return nil }
        self.address = address
        self.token = token
        self.key = key
        self.aes = aes
    }

    func plain(_ body: [UInt8]) -> [UInt8] { Self.scramble(body, address) }
    func seal(_ body: [UInt8]) -> [UInt8] { plain(aes.counterMode(body, firstBlock: Self.firstBlock)) }
    func open(_ body: [UInt8]) -> [UInt8] { aes.counterMode(plain(body), firstBlock: Self.firstBlock) }

    func message(_ command: HuaweiAHCommand, _ body: [UInt8]) -> ScaleGattCommand {
        // Only the profile is encrypted. Its length byte leaves out the last two bytes, as the maker's app does.
        let bytes = command == .profile
            ? [0xDC, 0x0E, command.rawValue] + seal(body)
            : [0xDB, UInt8(body.count + 1), command.rawValue] + plain(body)
        return .write(service: "FAA0", characteristic: "FAA1", bytes: bytes, withResponse: true)
    }

    private static func scramble(_ body: [UInt8], _ address: [UInt8]) -> [UInt8] {
        body.enumerated().map { $0.element ^ address[$0.offset % 6] }
    }
}

/// The wearer as the scale wants to know them. The scale works out fat from this.
enum HuaweiAHProfile {
    static func body(token: [UInt8], user: ScaleUser, tenthsKg: Int) -> [UInt8] {
        let age = UInt8(min(max(user.age, 0), 127))
        return token + [
            age | (user.male ? 0 : 0x80),
            UInt8(ScaleNumber.whole(user.heightCm, in: 0...255)),
            0,
            UInt8(truncatingIfNeeded: tenthsKg), UInt8(truncatingIfNeeded: tenthsKg >> 8),
            0xFF, 0xFF, // Resistance unknown.
            0x1C, 0xE2, // Constant, and not counted in the message's length byte.
        ]
    }

    /// The weight for the profile in 0.1 kg, never 0: the scale would ask for the profile again without end.
    static func tenthsKg(session: Double?, saved: Double?, heightCm: Double) -> Int {
        let limit = 1...0xFFFF
        if let session, session > 0 { return ScaleNumber.whole((session * 10).rounded(), in: limit) }
        if let saved, saved < 6000 { return ScaleNumber.whole((saved * 10).rounded(), in: limit) }
        let metres = heightCm / 100
        guard metres > 0.5, metres < 10 else { return 700 }
        // A body mass index of 22. The small addition keeps a product such as 640.9999 from losing a step.
        return ScaleNumber.whole(22 * metres * metres * 10 + 1e-6, in: limit)
    }
}

/// One connection to an AH100 or CH100.
struct HuaweiAHSession: Sendable {
    private enum Login { case waiting, registering, retrying, accepted, over }
    /// More stored weigh-ins than this are left for the next connection, so a faulty scale cannot keep the link busy.
    private static let mostStored = 200

    private var cipher: HuaweiAHCipher?
    private var login = Login.waiting
    private var refusals = 0
    private var stored = 0
    private var lastKg: Double?

    mutating func start(_ context: ScaleGattContext) -> ScaleGattOutput {
        self = HuaweiAHSession()
        let slot = UInt8(truncatingIfNeeded: HuaweiSaved.userSlot(context.saved))
        // A wrong address leads to refusals, and refusals lead to a new user on a shared scale. So write nothing.
        guard let address = HuaweiSaved.address(context.saved[HuaweiKeys.address]),
              let cipher = HuaweiAHCipher(address: address, slot: slot) else {
            login = .over
            return ScaleGattOutput(finished: true)
        }
        self.cipher = cipher
        // The scale speaks first.
        return ScaleGattOutput(commands: [.subscribe(service: "FAA0", characteristic: "FAA2")])
    }

    mutating func receive(_ characteristic: String, _ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard characteristic.uppercased() == "FAA2", bytes.count >= 3, login != .over, let cipher else { return ScaleGattOutput() }
        let body = Array(bytes[3...])
        switch (bytes[0], bytes[2]) {
        case (0xBD, 0x00): return login == .accepted ? ScaleGattOutput() : answer([cipher.message(.login, cipher.token)])
        case (0xBD, 0x26): return verdict(cipher.plain(body), context)
        case (0xBD, 0x27) where login == .registering:
            login = .retrying
            return answer([cipher.message(.login, cipher.token)])
        case (0xBD, 0x20) where login == .accepted: return answer([profile(context, cipher)])
        case (0xBC, 0x0E) where login == .accepted: return weighIn(cipher.open(body), isStored: false, context)
        case (0xBC, 0x10) where login == .accepted: return weighIn(cipher.open(body), isStored: true, context)
        default: return ScaleGattOutput()
        }
    }

    private mutating func verdict(_ body: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let result = body.first, login != .accepted, let cipher else { return ScaleGattOutput() }
        if result == 1 {
            login = .accepted
            return answer([cipher.message(.unit, [1]), cipher.message(.clock, HuaweiClock.message(context.now)), profile(context, cipher), cipher.message(.version, [])])
        }
        switch login {
        case .waiting:
            refusals += 1
            if refusals < 3 { return answer([cipher.message(.login, cipher.token)]) }
            login = .registering
            return answer([cipher.message(.register, cipher.token)])
        default:
            // Registered once and still refused. Trying on could fill a shared scale with users.
            login = .over
            return ScaleGattOutput(finished: true)
        }
    }

    private mutating func weighIn(_ body: [UInt8], isStored: Bool, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard body.count >= 15, let cipher,
              let tenths = ScaleBytes.u16le(body, 1), let fat = ScaleBytes.u16le(body, 3),
              let ohm = ScaleBytes.u16le(body, 13) else { return ScaleGattOutput() }
        var out = answer([cipher.message(.gotWeighIn, [0])])
        if isStored, stored < Self.mostStored {
            stored += 1
            out.commands.append(cipher.message(.nextStored, [1]))
        }
        // The first byte is the slot. Another slot is another person, so the weight must not become the wearer's.
        guard let kg = BodyLimits.possible(Double(tenths) / 10, BodyLimits.weightKg), body[0] == cipher.token[6] else { return out }

        let moment = HuaweiClock.date(body, at: 5).flatMap { RecordTime.isTooFarAhead($0, now: context.now) ? nil : $0 }
        // A live weigh-in happens now, whatever the scale's clock says. A stored one without a moment has no place.
        if isStored, moment == nil { return out }

        var reading = ScaleMeasurement(weightKg: kg)
        reading.timestamp = moment
        if (1...3999).contains(ohm) { reading.resistanceOhm = Double(ohm) }
        if BodyLimits.knowsBody(context.user) { reading.bodyFatPercent = BodyLimits.possible(Double(fat) / 10, BodyLimits.fatPercent) }
        out.measurements = [reading]
        out.save = [HuaweiKeys.lastWeight: String(reading.weightKg)]
        lastKg = reading.weightKg
        return out
    }

    private func profile(_ context: ScaleGattContext, _ cipher: HuaweiAHCipher) -> ScaleGattCommand {
        let weight = HuaweiAHProfile.tenthsKg(session: lastKg, saved: HuaweiSaved.lastWeightKg(context.saved), heightCm: context.user.heightCm)
        return cipher.message(.profile, HuaweiAHProfile.body(token: cipher.token, user: context.user, tenthsKg: weight))
    }

    private func answer(_ commands: [ScaleGattCommand]) -> ScaleGattOutput { ScaleGattOutput(commands: commands) }
}
