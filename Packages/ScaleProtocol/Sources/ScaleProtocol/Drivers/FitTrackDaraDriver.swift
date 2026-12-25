import Foundation

/// FitTrack Dara. Source: protocol notes, section 6.
///
/// The scale sends live weights, a settled one, then its own composition value by value or packed in one frame.
public struct FitTrackDaraDriver: ScaleGattDriver {
    public let id = "fittrack-dara"
    public let displayName = "FitTrack Dara 2.0"

    private static let service = "FFB0"
    private static let writes = "FFB1"
    private static let notifications = "FFB2"
    /// How long the scale gets to send its composition after the weight settled.
    private static let compositionWait: TimeInterval = 10
    /// The scale does not always mark a weight as settled. This many equal ones in a row count as such.
    private static let equalWeightsToSettle = 4
    private static let acceptedTenthsOfKg = 1...5999

    private struct Session {
        var isDone = false
        var lastWeight: Int?
        var equalWeights = 0
        var settledWeight: Int?
        var values: [Int: Int] = [:]
        /// Set once per connection and never moved, so a scale that keeps talking cannot delay the reading.
        var deadline: Date?
    }

    private var session = Session()
    private let fixedTimeZone: TimeZone?

    public init() { self.init(timeZone: nil) }

    /// Tests set the time zone. The app leaves it nil, which takes the phone's own at the time of use.
    init(timeZone: TimeZone?) { fixedTimeZone = timeZone }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { ad.name.uppercased().hasPrefix("FITTRACK") }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        session = Session()
        let commands = Self.startCommands(user: context.user, now: context.now, timeZone: fixedTimeZone ?? .current)
        return ScaleGattOutput(commands: [.subscribe(service: Self.service, characteristic: Self.notifications)]
            + commands.map {
                .write(service: Self.service, characteristic: Self.writes, bytes: $0, withResponse: false)
            })
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard !session.isDone, characteristic.uppercased() == Self.notifications else { return ScaleGattOutput() }
        var output = ScaleGattOutput()
        switch FitTrackDaraMessage(bytes) {
        case .weight(let tenths, let isSettled)?:
            guard Self.acceptedTenthsOfKg.contains(tenths) else { break }
            output.liveKg = Double(tenths) / 10
            noteWeight(tenths, isSettled: isSettled, now: context.now)
        case .value(let index, let value)?:
            noteValue(value, at: index)
        case .packed(let values)?:
            for (index, value) in values.enumerated() { noteValue(value, at: index) }
            startWait(context.now)
        case .end?:
            if let reading = takeReading(context.user) { return ScaleGattOutput(measurements: [reading], finished: true) }
        case nil:
            break
        }
        // A packed frame can start the wait before any weight. When that wait is over, the first settled weight ends it.
        if let deadline = session.deadline, deadline <= context.now, session.settledWeight != nil,
           let reading = takeReading(context.user) {
            output.measurements = [reading]
            output.finished = true
            return output
        }
        output.wakeAfter = timeLeft(context.now)
        return output
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        guard !session.isDone, let deadline = session.deadline else { return ScaleGattOutput() }
        guard deadline <= context.now else { return ScaleGattOutput(wakeAfter: timeLeft(context.now)) }
        guard let reading = takeReading(context.user) else { return ScaleGattOutput() }
        return ScaleGattOutput(measurements: [reading], finished: true)
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        guard !session.isDone else { return ScaleGattOutput() }
        let reading = takeReading(context.user)
        session.isDone = true
        return ScaleGattOutput(measurements: reading.map { [$0] } ?? [])
    }

    // MARK: What the scale said

    private mutating func noteWeight(_ tenths: Int, isSettled: Bool, now: Date) {
        session.equalWeights = tenths == session.lastWeight ? min(session.equalWeights + 1, Self.equalWeightsToSettle) : 1
        session.lastWeight = tenths
        // Once settled, only the scale's own mark changes it: the wearer may step off, or something else may lie
        // on the scale, while the composition is still awaited.
        guard isSettled || (session.settledWeight == nil && session.equalWeights >= Self.equalWeightsToSettle) else { return }
        session.settledWeight = tenths
        startWait(now)
    }

    /// 0 means "not measured", as with socks on.
    private mutating func noteValue(_ value: Int, at index: Int) {
        guard value > 0 else { return }
        session.values[index] = value
    }

    private mutating func startWait(_ now: Date) {
        if session.deadline == nil { session.deadline = now.addingTimeInterval(Self.compositionWait) }
    }

    private func timeLeft(_ now: Date) -> TimeInterval? {
        guard let left = session.deadline?.timeIntervalSince(now), left > 0 else { return nil }
        return left
    }

    // MARK: Reading

    /// The connection's one reading, or nil while no weight is known.
    private mutating func takeReading(_ user: ScaleUser) -> ScaleMeasurement? {
        let sentWeight = session.values[0].flatMap { Self.acceptedTenthsOfKg.contains($0) ? $0 : nil }
        guard let weight = sentWeight ?? session.settledWeight ?? session.lastWeight,
              let kg = BodyLimits.possible(Double(weight) / 10, BodyLimits.weightKg) else { return nil }
        session.isDone = true
        var reading = ScaleMeasurement(weightKg: kg)
        guard BodyLimits.knowsBody(user) else { return reading }
        let values = session.values
        func tenths(_ index: Int) -> Double? { values[index].map { Double($0) / 10 } }
        reading.bodyFatPercent = tenths(2)
        reading.visceralFat = values[4].map(Double.init)
        reading.fatFreeMassKg = tenths(5)
        reading.boneKg = tenths(7)
        reading.waterPercent = tenths(8)
        BodyLimits.removeImpossible(from: &reading)
        return reading
    }

    // MARK: Commands

    private static func startCommands(user: ScaleUser, now: Date, timeZone: TimeZone) -> [[UInt8]] {
        let date = WallClock(now, in: timeZone)
        func byte(_ value: Int) -> UInt8 { UInt8(clamping: value) }
        let year = min(max(date.year, 2000), 2099) - 2000
        let height = ScaleNumber.whole(user.heightCm, in: 0...255)
        return [
            command(0xF7, 0, 0, 0),
            command(0xFA, 0, 0, 0),
            command(0xFB, user.male ? 1 : 2, byte(user.age), byte(height)),
            command(0xFD, byte(year), byte(date.month), byte(date.day)),
            command(0xFC, byte(date.hour), byte(date.minute), byte(date.second)),
            command(0xFE, 0x06, 0x00, 0),   // 00 shows kilograms
        ]
    }

    private static func command(_ code: UInt8, _ a: UInt8, _ b: UInt8, _ c: UInt8) -> [UInt8] {
        let content: [UInt8] = [code, a, b, c, 0xCC]
        return [0xAC, 0x02] + content + [content.reduce(0, &+)]
    }
}

private enum FitTrackDaraMessage {
    case weight(tenthsOfKg: Int, isSettled: Bool)
    /// One composition value and its index.
    case value(index: Int, Int)
    /// Values of index 0 to 3 in one long frame.
    case packed([Int])
    case end

    init?(_ bytes: [UInt8]) {
        // The two long frames have no known checksum, so they are told apart before the ordinary check.
        if bytes.count >= 20 {
            if bytes[0] == 0x01, bytes[1] == 0x00 { self = .end; return }
            if bytes[0] == 0xAC, bytes[2] == 0xFF {
                self = .packed([12, 14, 16, 18].compactMap { ScaleBytes.u16be(bytes, $0) })
                return
            }
        }
        guard bytes.count >= 8, bytes[0] == 0xAC, bytes[2...6].reduce(0, &+) == bytes[7] else { return nil }
        switch bytes[6] {
        case 0xCE, 0xCA:
            self = .weight(tenthsOfKg: Int(bytes[2]) << 8 | Int(bytes[3]), isSettled: bytes[6] == 0xCA)
        case 0xCB where bytes[2] == 0xFE:
            self = .value(index: Int(bytes[3]), Int(bytes[4]) << 8 | Int(bytes[5]))
        default:
            return nil
        }
    }
}
