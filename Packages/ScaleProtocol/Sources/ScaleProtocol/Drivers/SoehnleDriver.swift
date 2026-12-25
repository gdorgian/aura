import Foundation

/// Soehnle Shape and Style, from the protocol notes. The scale holds up to seven people. Aura takes a place
/// only with the wearer's agreement, asks only for that place's records and changes nobody else's.
/// The command that resets the scale is deliberately not here.
public struct SoehnleDriver: ScaleGattDriver {
    public let id = "soehnle"
    public let displayName = "Soehnle Scale"

    private static let ownService = "352E3000-28E9-40B8-A361-6DB4CCA4147C"
    private static let records = "352E3001-28E9-40B8-A361-6DB4CCA4147C"
    private static let otherRecords = "352E3004-28E9-40B8-A361-6DB4CCA4147C"
    private static let commands = "352E3002-28E9-40B8-A361-6DB4CCA4147C"
    private static let userService = "181C", controlPoint = "2A9F"
    private static let numberKey = "scaleIndex", statusKey = "status"
    private static let numbers = 1...7

    /// The request the scale has not answered yet, by its first byte.
    private enum Request: UInt8 { case create = 0x01, use = 0x02 }

    private let zone: TimeZone
    private var waitingFor: Request?
    /// The wearer's number, as long as the scale has not said that it no longer knows it.
    private var number: Int?
    /// The scale sends its stored records again on every request.
    private var timesGiven: Set<Int> = []

    public init() { self.init(zone: .current) }

    init(zone: TimeZone) { self.zone = zone }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ["Shape200", "Shape100", "Shape50", "Style100"].contains { ad.name.hasPrefix($0) }
    }

    // MARK: Conversation

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        self = Self(zone: zone)
        number = ScaleNumber.saved(context.saved[Self.numberKey], in: Self.numbers)
        guard number != nil || hasAgreed(context) else { return stop(status: "needs-registration-consent") }
        let request = if let number { useUser(number) } else { createUser() }
        return ScaleGattOutput(commands: [
            .subscribe(service: "180F", characteristic: "2A19"),
            .read(service: "180F", characteristic: "2A19"),
            write("1805", "2A2B", clockBytes(context.now)),
            // Listening must come before the request, or its answer is lost.
            .subscribe(service: Self.userService, characteristic: Self.controlPoint),
            request,
        ])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        switch characteristic.uppercased() {
        case Self.controlPoint: return answer(bytes, context)
        case Self.records: return record(bytes, context)
        default: return ScaleGattOutput()
        }
    }

    private mutating func answer(_ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard bytes.count >= 3, bytes[0] == 0x20, let request = waitingFor, bytes[1] == request.rawValue else {
            return ScaleGattOutput()
        }
        let accepted = bytes[2] == 0x01
        switch request {
        case .create:
            guard bytes.count >= 4 else { return ScaleGattOutput() }
            waitingFor = nil
            let given = Int(bytes[3])
            guard accepted, Self.numbers.contains(given) else { return stop(status: "user-create-failed") }
            number = given
            return ScaleGattOutput(commands: profileAndRecords(of: given, context.user),
                                   save: [Self.numberKey: String(given), Self.statusKey: "step-on-for-reference"])
        case .use:
            waitingFor = nil
            if accepted, let number { return ScaleGattOutput(commands: profileAndRecords(of: number, context.user)) }
            // The place may be someone else's by now, so its records no longer count as the wearer's.
            number = nil
            guard hasAgreed(context) else { return stop(status: "needs-registration-consent") }
            return ScaleGattOutput(commands: [createUser()])
        }
    }

    private func hasAgreed(_ context: ScaleGattContext) -> Bool { context.saved[ScaleCatalogEntry.allowProfileKey] == "true" }

    private func stop(status: String) -> ScaleGattOutput {
        ScaleGattOutput(save: [Self.statusKey: status], finished: true)
    }

    // MARK: Records

    private mutating func record(_ b: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard b.count == 15, b[0] == 0x09, let number, Int(b[1]) == number,
              let year = ScaleBytes.u16be(b, 2), let tenths = ScaleBytes.u16be(b, 9),
              let kg = BodyLimits.possible(Double(tenths) / 10, BodyLimits.weightKg),
              let ohm5 = ScaleBytes.u16be(b, 11), let ohm50 = ScaleBytes.u16be(b, 13),
              let time = WallClock(year: year, month: Int(b[4]), day: Int(b[5]), hour: Int(b[6]), minute: Int(b[7]),
                                           second: Int(b[8])).unixSeconds(in: zone),
              !RecordTime.isTooFarAhead(time, now: context.now),
              timesGiven.insert(time).inserted else { return ScaleGattOutput() }
        var reading = ScaleMeasurement(weightKg: kg)
        reading.timestamp = RecordTime.date(time)
        // The resistance stays out of the reading: the record has two and the reading holds one.
        if let person = MiRenphoFormulas.Person(weightKg: reading.weightKg, ohm: Double(ohm50), user: context.user) {
            MiRenphoFormulas.soehnle(person, ohm5kHz: Double(ohm5)).write(to: &reading)
        }
        return ScaleGattOutput(measurements: [reading])
    }

    // MARK: Commands

    // Both requests carry the consent code 0.
    private mutating func useUser(_ number: Int) -> ScaleGattCommand {
        waitingFor = .use
        return write(Self.userService, Self.controlPoint, [Request.use.rawValue, UInt8(number), 0, 0])
    }

    private mutating func createUser() -> ScaleGattCommand {
        waitingFor = .create
        return write(Self.userService, Self.controlPoint, [Request.create.rawValue, 0, 0])
    }

    /// The request for records comes last: by then the scale knows the profile and Aura listens.
    private func profileAndRecords(of number: Int, _ user: ScaleUser) -> [ScaleGattCommand] {
        let height = ScaleNumber.whole(user.heightCm, in: 0...300)
        return [
            write(Self.userService, "2A80", [UInt8(clamping: user.age)]),
            write(Self.userService, "2A8C", [user.male ? 0 : 1]),
            write(Self.userService, "2A8E", ScaleNumber.littleEndian16(height)),
            .subscribe(service: Self.ownService, characteristic: Self.records),
            .subscribe(service: Self.ownService, characteristic: Self.otherRecords),
            write(Self.ownService, Self.commands, [0x09, UInt8(number)]),
        ]
    }

    private func write(_ service: String, _ characteristic: String, _ bytes: [UInt8]) -> ScaleGattCommand {
        .write(service: service, characteristic: characteristic, bytes: bytes, withResponse: true)
    }

    /// Nine bytes with Sunday as 1, unlike the Bluetooth standard. Kept until a real scale has been tried.
    private func clockBytes(_ now: Date) -> [UInt8] {
        let t = WallClock(now, in: zone)
        return t.bytes + [UInt8(t.weekday + 1), 0]
    }
}
