import Foundation

/// Picooc scales that accept a connection. Source: protocol notes, section 3.
///
/// The scale leads: it asks for the time and the wearer's profile, sends weights and repeats what is not answered.
/// It hangs up when it is done, so this driver never marks the session finished.
public struct PicoocDriver: ScaleGattDriver {
    public let id = "picooc"
    public let displayName = "Picooc"

    private static let service = "FFF0"
    private static let notifications = "FFF1"
    private static let writes = "FFF2"
    /// The scale needs a moment between an answer and the profile.
    private static let profileDelay: TimeInterval = 0.1
    /// With the link still open, this much quiet after the last value means nothing more will come.
    private static let quietTime: TimeInterval = 8
    private static let acceptedWeight = 2.0...250.0

    private struct Session {
        /// Newer models expect another first byte. The scale's own messages tell which it is.
        var replyPrefix: UInt8 = 0xF1
        var hasGreeted = false
        /// When each profile that is owed has to go out, earliest first.
        var profilesDue: [Date] = []
        var quietAt: Date?
        var weightKg: Double?
        var hasSettled = false
        var ohm: Double?
        var heartRate: Int?
        var composition: PicoocComposition?
        var isDelivered = false
    }

    private var session = Session()

    public init() {}

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        let name = ad.name.lowercased()
        // The "picooc-l" models only broadcast and refuse a connection.
        return (name.hasPrefix("picooc") && !name.hasPrefix("picooc-l")) || name.hasPrefix("latin-")
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        session = Session()
        return ScaleGattOutput(commands: [.subscribe(service: Self.service, characteristic: Self.notifications)])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard characteristic.uppercased() == Self.notifications, let type = bytes.first else { return ScaleGattOutput() }
        let now = context.now
        var output = ScaleGattOutput()
        switch type {
        case 0x51, 0x3A:
            if type == 0x51 { session.replyPrefix = 0xA1 }
            output.commands = [write(timeMessage(type: 0x3A, now: now))]
            if !session.hasGreeted {
                session.hasGreeted = true
                session.profilesDue.append(now.addingTimeInterval(Self.profileDelay))
            }
        case 0x35:
            output.commands = [write(timeMessage(type: type, now: now))]
        case 0x30:
            output.commands = [acknowledge(type)]
            session.profilesDue.append(now.addingTimeInterval(Self.profileDelay))
        case 0x39, 0x52:
            if type == 0x52 { session.replyPrefix = 0xA1 }
            output.commands = [acknowledge(type)]
            output.liveKg = noteWeight(PicoocWeight(bytes), now: now)
        case 0x32:
            output.commands = [acknowledge(type)]
            noteComposition(PicoocComposition(bytes), now: now)
        case 0x3C:
            output.commands = [acknowledge(type)]
            if let rate = Self.heartRate(bytes) { session.heartRate = rate }
            restartQuiet(now)
        case 0x36, 0x37, 0x3E, 0x3F:
            // Content unknown, but the scale waits for the answer.
            output.commands = [acknowledge(type)]
        default:
            break
        }
        output.wakeAfter = timeLeft(now)
        return output
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        let now = context.now
        var output = ScaleGattOutput()
        let due = session.profilesDue.filter { $0 <= now }.count
        session.profilesDue.removeAll { $0 <= now }
        output.commands = (0..<due).map { _ in write(Self.profile(context.user)) }
        if let quietAt = session.quietAt, quietAt <= now, let reading = takeReading(context.user) {
            output.measurements = [reading]
        }
        output.wakeAfter = timeLeft(now)
        return output
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        // The scale often hangs up before the weight settled. The app asks the wearer about a doubtful one.
        let reading = takeReading(context.user)
        session = Session()
        session.isDelivered = true
        return ScaleGattOutput(measurements: reading.map { [$0] } ?? [])
    }

    // MARK: What the scale said

    /// Returns the weight to show, if the message had a usable one.
    private mutating func noteWeight(_ message: PicoocWeight?, now: Date) -> Double? {
        guard let message else { return nil }
        let isUsable = Self.acceptedWeight.contains(message.weightKg)
        if isUsable, message.isSettled, session.hasSettled, let known = session.weightKg,
           abs(message.weightKg - known) > ScaleGuest.limitKg {
            // Another person has stepped on: what was measured on the last one is not theirs.
            (session.ohm, session.heartRate, session.composition) = (nil, nil, nil)
        }
        // A weight that still moves counts only until one has settled: later it is somebody stepping off.
        if message.isSettled || !session.hasSettled {
            if message.tenthsOfOhm > 0 { session.ohm = Double(message.tenthsOfOhm) / 10 }
            if isUsable { session.weightKg = message.weightKg }
        }
        if isUsable, message.isSettled { session.hasSettled = true }
        if message.isSettled { restartQuiet(now) }
        return isUsable ? message.weightKg : nil
    }

    private mutating func noteComposition(_ message: PicoocComposition?, now: Date) {
        guard let message else { return }
        if Self.acceptedWeight.contains(message.weightKg) {
            session.weightKg = message.weightKg
            session.hasSettled = true
        }
        if message.ohm > 0 { session.ohm = message.ohm }
        session.composition = message
        restartQuiet(now)
    }

    private static func heartRate(_ bytes: [UInt8]) -> Int? {
        let rate = bytes.count >= 5 ? ScaleBytes.u16be(bytes, 2) : bytes.count >= 3 ? Int(bytes[2]) : nil
        return rate.flatMap { (30...250).contains($0) ? $0 : nil }
    }

    // MARK: Waiting

    private mutating func restartQuiet(_ now: Date) {
        guard !session.isDelivered, session.weightKg != nil else { return }
        session.quietAt = now.addingTimeInterval(Self.quietTime)
    }

    private func timeLeft(_ now: Date) -> TimeInterval? {
        (session.profilesDue + [session.quietAt].compactMap { $0 }).min().map { max(0, $0.timeIntervalSince(now)) }
    }

    // MARK: Reading

    /// The connection's one reading, or nil without a weight or after it was given.
    private mutating func takeReading(_ user: ScaleUser) -> ScaleMeasurement? {
        session.quietAt = nil
        guard !session.isDelivered, let weight = session.weightKg else { return nil }
        session.isDelivered = true
        var reading = ScaleMeasurement(weightKg: weight)
        reading.heartRate = session.heartRate
        // The scale works with the profile we send, so its own composition needs a known body too.
        guard BodyLimits.knowsBody(user) else { return reading }

        let ohm = session.ohm.flatMap { StandardImpedance.bodyRange.contains($0) ? $0 : nil }
        reading.resistanceOhm = ohm
        let estimate = ohm.flatMap { StandardImpedance.reading(weightKg: weight, ohm: $0, user: user) }
        // The scale sends no muscle and no energy, so these always come from the estimate.
        reading.musclePercent = estimate?.musclePercent
        reading.basalMetabolismKcal = estimate?.basalMetabolismKcal
        if let own = session.composition, BodyLimits.fatPercent.contains(own.bodyFatPercent) {
            reading.bodyFatPercent = own.bodyFatPercent
            reading.waterPercent = own.waterPercent
            reading.boneKg = own.boneKg
            reading.visceralFat = own.visceralLevel
            reading.fatFreeMassKg = weight * (1 - own.bodyFatPercent / 100)
        } else {
            reading.bodyFatPercent = estimate?.bodyFatPercent
            reading.waterPercent = estimate?.waterPercent
            reading.boneKg = estimate?.boneKg
            reading.fatFreeMassKg = estimate?.fatFreeMassKg
        }
        BodyLimits.removeImpossible(from: &reading)
        return reading
    }

    // MARK: Messages to the scale

    private func write(_ bytes: [UInt8]) -> ScaleGattCommand {
        .write(service: Self.service, characteristic: Self.writes, bytes: bytes, withResponse: false)
    }

    private func acknowledge(_ type: UInt8) -> ScaleGattCommand { write([session.replyPrefix, 0x03, type]) }

    private func timeMessage(type: UInt8, now: Date) -> [UInt8] {
        [session.replyPrefix, 0x0A, type] + ScaleNumber.bigEndian32(ScaleNumber.unixSeconds(now)) + [0x00, 0x00, 0x00]
    }

    static func profile(_ user: ScaleUser) -> [UInt8] {
        // Half centimetres above 100 cm. The scale's own maths starts at 18 years.
        let height = ScaleNumber.whole((10 * user.heightCm - 1000) / 5 + 0.5, in: 0...255)
        let age = min(max(user.age, 18), 255)
        return [0x31, 0x06, 0x01, user.male ? 1 : 2, UInt8(height), UInt8(age)]
    }
}

/// Types 39 and 52. Three lengths exist, and only the longest says whether the weight settled.
private struct PicoocWeight {
    let weightKg: Double
    let tenthsOfOhm: Int
    let isSettled: Bool

    init?(_ bytes: [UInt8]) {
        guard bytes.count >= 10, let weight = ScaleBytes.u16be(bytes, 6), let impedance = ScaleBytes.u16be(bytes, 8) else {
            return nil
        }
        if bytes[1] == 0x0A || (bytes[1] == 0x0D && bytes.count >= 13) {
            isSettled = true
        } else if bytes.count >= 16 {
            isSettled = bytes[15] == 0
        } else {
            return nil
        }
        weightKg = Double(weight) / 20
        tenthsOfOhm = impedance
    }
}

/// Type 32: the composition as the scale worked it out.
private struct PicoocComposition {
    let weightKg, bodyFatPercent, waterPercent, boneKg, visceralLevel, ohm: Double

    init?(_ bytes: [UInt8]) {
        guard bytes.count >= 20 else { return nil }
        func number(_ offset: Int) -> Double { Double(Int(bytes[offset]) << 8 | Int(bytes[offset + 1])) }
        weightKg = number(2) / 20
        bodyFatPercent = number(4) / 10
        waterPercent = number(6) / 10
        boneKg = number(10) / 20
        visceralLevel = Double(bytes[14])
        ohm = number(18)
    }
}
