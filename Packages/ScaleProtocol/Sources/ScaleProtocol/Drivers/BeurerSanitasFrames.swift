import Foundation

/// The three families of older models. They speak the same protocol with a different start byte.
enum BeurerOlderModel: Sendable {
    case bf700, bf710, sbf70

    init?(name: String) {
        let name = name.lowercased()
        func isOne(of models: String...) -> Bool { models.contains { name.contains($0) } }
        // The order decides: a scale called only "BF700" is of the BF710 kind.
        if isOne(of: "bf-700", "beurer bf700", "bf-800", "beurer bf800", "rt-libra-b", "rt-libra-w", "libra-b", "libra-w") {
            self = .bf700
        } else if isOne(of: "bf700", "beurer bf710") {
            self = .bf710
        } else if isOne(of: "sanitas sbf70", "sbf75", "aicdscale1") {
            self = .sbf70
        } else {
            return nil
        }
    }

    var startByte: UInt8 { self == .bf700 ? 0xF7 : 0xE7 }

    var displayName: String {
        switch self {
        case .bf700: return "Beurer BF700/800 / Runtastic Libra"
        case .bf710: return "Beurer BF710"
        case .sbf70: return "Sanitas SBF70 / SilverCrest SBF75 / Crane"
        }
    }
}

/// Command numbers of the older models. The protocol also has 43, which deletes a user's weigh-ins. It is
/// left out on purpose: the scale is shared and Aura deletes nothing.
enum BeurerOlderCommand {
    static let addUser: UInt8 = 0x31, listUsers: UInt8 = 0x33, user: UInt8 = 0x34, details: UInt8 = 0x36
    static let startMeasuring: UInt8 = 0x40, stored: UInt8 = 0x41, storedPart: UInt8 = 0x42
    static let status: UInt8 = 0x4F
    static let liveWeight: UInt8 = 0x58, livePart: UInt8 = 0x59
    static let answer: UInt8 = 0xF0, acknowledge: UInt8 = 0xF1
}

/// What the scale sends. Frames that are too short for their kind do not become one.
enum BeurerOlderFrame: Equatable, Sendable {
    /// One frame of a transfer, counted from 1.
    struct Part: Equatable, Sendable {
        let count: UInt8
        let number: UInt8
        var isLast: Bool { number >= count }
    }

    case hello
    case answer(command: UInt8, data: [UInt8])
    case user(Part, BeurerOlderUser)
    case stored(Part, half: [UInt8])
    case live(Part, body: [UInt8])
    case liveWeight(kg: Double, isSettling: Bool)

    init?(_ bytes: [UInt8], startByte: UInt8) {
        guard let first = bytes.first, bytes.count >= 2 else { return nil }
        if first == startByte & 0xF0 | 6 {
            self = .hello
            return
        }
        guard first == startByte, bytes.count >= 3 else { return nil }
        let data = Array(bytes[2...])
        switch bytes[1] {
        case BeurerOlderCommand.answer:
            self = .answer(command: data[0], data: Array(data.dropFirst()))
        case BeurerOlderCommand.liveWeight:
            guard let count = ScaleBytes.u16be(bytes, 3) else { return nil }
            self = .liveWeight(kg: Double(count) / 20, isSettling: bytes[2] != 0)
        case BeurerOlderCommand.user:
            guard let part = Self.part(bytes), let user = BeurerOlderUser(bytes) else { return nil }
            self = .user(part, user)
        case BeurerOlderCommand.storedPart:
            guard let part = Self.part(bytes) else { return nil }
            self = .stored(part, half: Array(bytes[4...]))
        case BeurerOlderCommand.livePart:
            guard let part = Self.part(bytes) else { return nil }
            self = .live(part, body: Array(bytes[4...]))
        default:
            return nil
        }
    }

    private static func part(_ bytes: [UInt8]) -> Part? {
        guard bytes.count > 4, bytes[3] > 0 else { return nil }
        return Part(count: bytes[2], number: bytes[3])
    }
}

enum BeurerOlderNumber {
    static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64? {
        guard let high = ScaleBytes.u32be(bytes, offset), let low = ScaleBytes.u32be(bytes, offset + 4) else { return nil }
        return UInt64(high) << 32 | UInt64(low)
    }

    static func bytes(_ id: UInt64) -> [UInt8] {
        (0..<8).map { UInt8(truncatingIfNeeded: id >> (56 - 8 * $0)) }
    }
}

struct BeurerOlderUser: Equatable, Sendable {
    let id: UInt64
    let initials: String
    let birthYear: Int

    init?(_ frame: [UInt8]) {
        guard frame.count >= 16, let id = BeurerOlderNumber.u64(frame, 4) else { return nil }
        self.id = id
        initials = StandardScaleText.latin1(frame[12...14])
        birthYear = 1900 + Int(frame[15])
    }

    /// A guess for a wearer whose id is not saved. A user without initials fits every name, so never matches.
    /// Earlier versions of Aura registered the wearer as "Noop"; without that name they would be registered twice.
    func looksLike(_ profile: ScaleUserProfile) -> Bool {
        func folded(_ text: String) -> String { StandardScaleText.withoutAccents(text).lowercased() }
        let mine = folded(initials)
        let names = profile.name == "Aura" ? [profile.name, "Noop"] : [profile.name]
        return !mine.isEmpty && birthYear == profile.birthday.year && names.contains { folded($0).hasPrefix(mine) }
    }
}

/// A user as the scale stores it, from the initials on.
struct BeurerOlderDetails: Equatable, Sendable {
    let bytes: [UInt8]

    /// Nil when the scale would store something untrue.
    init?(profile: ScaleUserProfile, user: ScaleUser) {
        let initials = Array(StandardScaleText.initials(StandardScaleText.withoutAccents(profile.name)).utf8)
        guard !initials.isEmpty, profile.birthday.isPlausible, let year = UInt8(exactly: profile.birthday.year - 1900),
              BodyLimits.knowsBody(user) else { return nil }
        let height = UInt8(ScaleNumber.whole(user.heightCm, in: 0...255))
        bytes = initials + Array(repeating: 0, count: 3 - initials.count)
            + [year, UInt8(profile.birthday.month - 1), UInt8(profile.birthday.day), height,
               (user.male ? 0x80 : 0) | ScaleUserProfile.activityOnScale]
    }

    /// True when a stored user cannot be this person. Heights are held to 5 cm, because a wearer may have
    /// corrected theirs since. An answer too short to tell contradicts nothing.
    static func contradict(_ answer: [UInt8], _ user: ScaleUser) -> Bool {
        // A result byte, then the layout of `bytes`: height is at 6 and sex at 7 of that.
        guard answer.count >= 9, BodyLimits.knowsBody(user) else { return false }
        return (answer[8] & 0x80 != 0) != user.male || abs(Double(answer[7]) - user.heightCm) > 5
    }
}

/// A finished weigh-in and the id of the person it is for.
struct BeurerOlderWeighIn: Equatable, Sendable {
    static let halfLength = 11

    let owner: UInt64
    let isLive: Bool
    let reading: ScaleMeasurement
    let seconds: Int

    init?(owner: UInt64, isLive: Bool, record: [UInt8]) {
        guard let (reading, seconds) = Self.read(record) else { return nil }
        self.owner = owner; self.isLive = isLive; self.reading = reading; self.seconds = seconds
    }

    /// The two halves joined. Bone is at 14, but its unit is not settled: as the notes have it an adult would
    /// get 10 to 15 kg, so it stays empty until a real scale's display has been compared.
    static func read(_ b: [UInt8]) -> (reading: ScaleMeasurement, seconds: Int)? {
        guard b.count >= 16, let time = ScaleBytes.u32be(b, 0), let weight = ScaleBytes.u16be(b, 4), weight > 0 else { return nil }
        // Some firmware sets the top bit of the time.
        let seconds = time & 0x7FFF_FFFF
        var reading = ScaleMeasurement(weightKg: Double(weight) / 20)
        reading.timestamp = Date(timeIntervalSince1970: Double(seconds))
        reading.resistanceOhm = ScaleBytes.u16be(b, 6).map { Double($0) }
        reading.bodyFatPercent = ScaleBytes.u16be(b, 8).map { Double($0) / 10 }
        reading.waterPercent = ScaleBytes.u16be(b, 10).map { Double($0) / 10 }
        reading.musclePercent = ScaleBytes.u16be(b, 12).map { Double($0) / 10 }
        return (reading, seconds)
    }
}

/// Joins the two halves of a record. A half that is short, missing or out of turn spoils the whole record.
struct BeurerOlderHalves: Sendable {
    private var first: (part: BeurerOlderFrame.Part, bytes: [UInt8])?

    mutating func start(_ part: BeurerOlderFrame.Part, _ bytes: [UInt8]) {
        first = bytes.count >= BeurerOlderWeighIn.halfLength ? (part, Array(bytes.prefix(BeurerOlderWeighIn.halfLength))) : nil
    }

    mutating func finish(_ part: BeurerOlderFrame.Part, _ bytes: [UInt8]) -> [UInt8]? {
        defer { first = nil }
        guard let first, first.part.count == part.count, Int(first.part.number) + 1 == Int(part.number) else { return nil }
        return first.bytes + bytes
    }
}
