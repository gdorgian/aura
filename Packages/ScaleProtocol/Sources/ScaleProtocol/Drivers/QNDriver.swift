import Foundation

/// QN scales and the brands that resell them, some Renpho among them. Source: protocol notes for the family.
///
/// Most scales get a fixed profile in place of their user 1. The owner has to agree to that first, and the driver
/// asks when it comes to it (`needsProfileAnswer`). A scale that calls itself Renpho is never asked about.
public struct QNDriver: ScaleGattDriver {
    public let id = "qn"
    public let displayName = "QN Scale"

    private static let mostMemoryQuestions = 10
    private static let universalProtocol: UInt8 = 0xFF

    private let displayInPounds: Bool
    private let athlete: Bool

    // From the advertisement.
    private var isRenpho = false
    private var mixesResistanceBits = false

    // One connection.
    private var protocolNumber: UInt8?
    private var weightInTenths = false
    private var sentSettings = false
    private var hasReported = false
    private var needsAnswer = false
    private var startedAt: Date?
    private var memoryQuestions = 0
    private var waitsForMemory = false

    public init() { self.init(displayInPounds: false) }
    init(displayInPounds: Bool = false, athlete: Bool = false) {
        self.displayInPounds = displayInPounds
        self.athlete = athlete
    }

    // MARK: Finding the scale

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        // This is the variant that only broadcasts. It has its own driver and refuses connections.
        if let data = ad.manufacturerData[0xFFFF], data.starts(with: [0xAA, 0xBB]) { return false }
        let services = Set(ad.serviceUUIDs.map(ScaleUUID.short))
        guard services.contains("FFE0") || services.contains("FFF0") else { return false }
        let name = ad.name.lowercased()
        return services.contains("AE00") || name == "fit plus"
            || ["qn-scale", "renpho-scale", "seb-scale"].contains { name.contains($0) }
    }

    public mutating func prepare(advertisement ad: ScaleAdvertisement) {
        // A later advertisement can come without the name.
        if !ad.name.isEmpty { isRenpho = ad.name.lowercased() == "renpho-scale" }
        let data = ad.manufacturerData.min { $0.key < $1.key }?.value ?? []
        mixesResistanceBits = data.count > 15 && data[15] & 0x04 != 0
    }

    // MARK: Events

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        protocolNumber = nil
        weightInTenths = false
        sentSettings = false
        hasReported = false
        needsAnswer = false
        startedAt = context.now
        memoryQuestions = 0
        waitsForMemory = false
        let places = [("FFE0", "FFE1"), ("FFE0", "FFE2"), ("FFF0", "FFF1")]
        return ScaleGattOutput(commands: places.filter { context.characteristics.contains($0.1) }
            .map { .subscribe(service: $0.0, characteristic: $0.1) })
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard ["FFE1", "FFF1"].contains(characteristic.uppercased()), bytes.count >= 3 else { return ScaleGattOutput() }
        // The number of the first message holds for the whole connection and goes into the answers.
        let number = protocolNumber ?? bytes[2]
        protocolNumber = number
        if startedAt == nil { startedAt = context.now }
        if bytes[0] == 0x21, !isRenpho {
            needsAnswer = context.saved[ScaleCatalogEntry.allowProfileKey] != "true"
            if needsAnswer { return ScaleGattOutput(needsProfileAnswer: true) }
        }
        var out = message(bytes, number, context)
        if needsAnswer { out.commands = [] }
        return out
    }

    private mutating func message(_ bytes: [UInt8], _ number: UInt8, _ context: ScaleGattContext) -> ScaleGattOutput {
        switch bytes[0] {
        case 0x12: return scaleInfo(bytes, number, context)
        case 0x14: return reply([0x20, 0x08, number] + Self.clock(context.now), context)
        case 0x21: return profile(number, context)
        case 0x10: return weightRecord(bytes, number, context)
        case 0x23: return memoryRecord(bytes, number, context)
        default: return ScaleGattOutput()
        }
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        guard waitsForMemory, !needsAnswer, let number = protocolNumber else { return ScaleGattOutput() }
        waitsForMemory = false
        return ScaleGattOutput(commands: memoryQuestion(number, context))
    }

    // MARK: Answers

    private mutating func scaleInfo(_ bytes: [UInt8], _ number: UInt8, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard bytes.count >= 11 else { return ScaleGattOutput() }
        weightInTenths = bytes[10] != 1
        guard !sentSettings else { return ScaleGattOutput() }
        sentSettings = true
        // The zeros switch the body measurement and the baby mode on universal scales and must stay zeros.
        let settings = Self.closed([0x13, 0x09, number, displayInPounds ? 2 : 1, 0x10, 0, 0, 0])
        let time = [0x02] + Self.clock(context.now)
        return ScaleGattOutput(commands: write(settings, to: ["FFE3", "FFF2"], context) + write(time, to: ["FFE4", "FFF2"], context))
    }

    private mutating func profile(_ number: UInt8, _ context: ScaleGattContext) -> ScaleGattOutput {
        var out = ScaleGattOutput()
        if isRenpho, number == Self.universalProtocol {
            // A guest: the scale works out fat from this and keeps no user.
            let user = context.user
            let millimetres = ScaleNumber.whole(user.heightCm, in: 40...240) * 10
            out = reply([0xA0, 0x0D, 0x02, 0xFE, 0xFF, 0xEE, user.male ? 0 : 1, UInt8(min(max(user.age, 0), 255)),
                         UInt8(millimetres >> 8), UInt8(millimetres & 0xFF), athlete ? 0x0E : 0x04, 0x02], context)
        } else {
            // Protocol notes: two fixed messages. The scale's own results are not used, so they need not fit the wearer.
            out.commands = reply([0xA0, 0x0D, 0x04, 0xFE, 0, 0, 0, 0, 0, 0, 0, 0], context).commands
                + reply([0xA0, 0x0D, 0x02, 0x01, 0x00, 0x08, 0x00, 0x21, 0x06, 0xB8, 0x04, 0x02], context).commands
        }
        if !hasReported { out.commands += memoryQuestion(number, context) }
        return out
    }

    private mutating func memoryQuestion(_ number: UInt8, _ context: ScaleGattContext) -> [ScaleGattCommand] {
        guard memoryQuestions < Self.mostMemoryQuestions else { return [] }
        memoryQuestions += 1
        return reply([0x22, 0x06, number, 0x00, 0x03], context).commands
    }

    // MARK: Weigh-ins

    private mutating func weightRecord(_ bytes: [UInt8], _ number: UInt8, _ context: ScaleGattContext) -> ScaleGattOutput {
        let universal = number == Self.universalProtocol
        guard let record = QNWeightRecord(bytes, universal: universal), record.isFinal else { return ScaleGattOutput() }
        var out = universal ? reply([0x1F, 0x05, number, 0x10], context) : ScaleGattOutput()
        guard !hasReported, let kg = QNWeightRecord.kilograms(record.rawWeight, inTenths: weightInTenths) else { return out }
        report(kg, rawOhm: record.rawOhm, rawFat: record.rawFat, universal: universal, &out, context)
        return out
    }

    private mutating func memoryRecord(_ bytes: [UInt8], _ number: UInt8, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard !hasReported else { return ScaleGattOutput() }
        let universal = number == Self.universalProtocol
        guard let record = QNMemoryRecord(bytes, ownFat: universal && isRenpho), isFromThisVisit(record, context) else {
            // Nothing yet, or somebody's earlier weigh-in.
            guard memoryQuestions < Self.mostMemoryQuestions else { return ScaleGattOutput() }
            waitsForMemory = true
            return ScaleGattOutput(wakeAfter: 5)
        }
        var out = ScaleGattOutput()
        report(record.weightKg, rawOhm: record.rawOhm, rawFat: record.rawFat, universal: universal, &out, context)
        return out
    }

    private func isFromThisVisit(_ record: QNMemoryRecord, _ context: ScaleGattContext) -> Bool {
        let moment = Date(timeIntervalSince1970: Double(record.clock + Self.clockStart))
        return moment.timeIntervalSince(startedAt ?? context.now) >= -90 && !RecordTime.isTooFarAhead(moment, now: context.now)
    }

    private mutating func report(_ weightKg: Double, rawOhm: Int, rawFat: Int?, universal: Bool,
                                 _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        hasReported = true
        waitsForMemory = false
        var reading = ScaleMeasurement(weightKg: weightKg)
        if rawOhm > 0 {
            let ohm: Double
            switch (universal, isRenpho) {
            case (false, _): ohm = Double(rawOhm)
            case (true, false): ohm = Double(rawOhm) / 10
            case (true, true): ohm = Double(mixesResistanceBits ? Self.unmixed(rawOhm) : rawOhm)
            }
            reading.resistanceOhm = ohm
            if universal, isRenpho {
                QNFormulas.addRenphoBody(to: &reading, weightKg: weightKg, user: context.user, fatPercent: rawFat.map { Double($0) / 10 })
            } else {
                QNFormulas.addBody(to: &reading, weightKg: weightKg, user: context.user, input: QNFormulas.input(ohm: ohm, universal: universal))
            }
        }
        out.measurements = [reading]
    }

    /// Some Renpho scales exchange bit 0 with bit 4 and bit 3 with bit 5 in both bytes, and say so when advertising.
    static func unmixed(_ value: Int) -> Int {
        value & 0xC6C6 | (value & 0x0101) << 4 | (value & 0x1010) >> 4 | (value & 0x0808) << 2 | (value & 0x2020) >> 2
    }

    // MARK: Sending

    /// The family counts seconds from 1 January 2000, 05:00 UTC.
    private static let clockStart = 946_702_800

    private static func clock(_ now: Date) -> [UInt8] {
        let seconds = ScaleNumber.whole(now.timeIntervalSince1970 - Double(clockStart), in: 0...0xFFFF_FFFF)
        return [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: seconds >> $0) }
    }

    private static func closed(_ message: [UInt8]) -> [UInt8] { message + [message.reduce(0, &+)] }

    private func reply(_ message: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        let place = context.characteristics.contains("FFF2") ? "FFF2" : "FFE3"
        return ScaleGattOutput(commands: write(Self.closed(message), to: [place], context))
    }

    private func write(_ bytes: [UInt8], to places: [String], _ context: ScaleGattContext) -> [ScaleGattCommand] {
        places.filter { context.characteristics.contains($0) }.map {
            .write(service: $0.hasPrefix("FFE") ? "FFE0" : "FFF0", characteristic: $0, bytes: bytes, withResponse: true)
        }
    }
}

/// A weight while somebody stands on the scale. The length tells the two layouts apart: with weights in 0.1 kg, the
/// low weight byte of a short record can look like the state byte of a long one.
struct QNWeightRecord {
    let rawWeight: Int
    let rawOhm: Int
    /// In 0.1 %, only in long records.
    let rawFat: Int?
    let isFinal: Bool

    init?(_ bytes: [UInt8], universal: Bool) {
        let isLong: Bool
        switch bytes.count {
        case 10, 11: isLong = false
        case 13...15: isLong = true
        default: return nil
        }
        guard let weight = ScaleBytes.u16be(bytes, isLong ? 5 : 3), let ohm = ScaleBytes.u16be(bytes, isLong ? 7 : 6) else { return nil }
        rawWeight = weight
        rawOhm = ohm
        // With 13 bytes the last one is the sum, so the field is not there.
        rawFat = bytes.count >= 14 ? ScaleBytes.u16be(bytes, 11) : nil
        if isLong {
            isFinal = bytes[4] == 2 || (bytes[4] == 1 && !universal)
        } else {
            isFinal = bytes[5] == 1
        }
    }

    /// What the scale says about its unit is not always true, but a wrong unit gives a weight nobody has.
    static func kilograms(_ raw: Int, inTenths: Bool) -> Double? {
        let tenths = Double(raw) / 10, hundredths = Double(raw) / 100
        let kg = inTenths ? (tenths >= 250 ? hundredths : tenths) : (hundredths <= 5 ? tenths : hundredths)
        return BodyLimits.possible(kg, BodyLimits.weightKg)
    }
}

/// A weigh-in the scale kept.
struct QNMemoryRecord {
    let clock: Int
    let weightKg: Double
    let rawOhm: Int
    let rawFat: Int?

    /// `ownFat`: the longer record of a Renpho scale, which also marks empty places.
    init?(_ bytes: [UInt8], ownFat: Bool) {
        guard bytes.count >= (ownFat ? 19 : 17), !ownFat || bytes[3] != 0,
              let clock = ScaleBytes.u32le(bytes, 6), let weight = ScaleBytes.u16be(bytes, 10),
              let ohm = ScaleBytes.u16be(bytes, 12), weight > 500, weight < 30_000 else { return nil }
        self.clock = clock
        weightKg = Double(weight) / 100
        rawOhm = ohm
        rawFat = ownFat ? ScaleBytes.u16be(bytes, 16) : nil
    }
}
