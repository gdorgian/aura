import Foundation

/// 1byone classic ("Health Scale").
public struct OneByoneDriver: ScaleGattDriver {
    public let id = "1byone-classic"
    public let displayName = "1byone (classic)"
    private var session: OneByoneClassicSession

    public init() { self.init(zone: .current) }

    init(zone: TimeZone) { session = OneByoneClassicSession(model: .oneByone, zone: zone) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        ad.name.lowercased().contains("health scale") && !OneByoneClassicSession.isEufy(ad.name)
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.connected(context) }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.received(characteristic, bytes, context)
    }
}

/// Eufy C1, P1 and A1: the same protocol with other rules for a final weigh-in.
public struct EufyC1P1A1Driver: ScaleGattDriver {
    public let id = "eufy-c1-p1-a1"
    public let displayName = "Eufy C1 / P1 / A1"
    private var session: OneByoneClassicSession

    public init() { self.init(zone: .current) }

    init(zone: TimeZone) { session = OneByoneClassicSession(model: .eufy, zone: zone) }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { OneByoneClassicSession.isEufy(ad.name) }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput { session.connected(context) }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        session.received(characteristic, bytes, context)
    }
}

/// The conversation both share, from the protocol notes. The scale keeps its stored records and sends all of
/// them each time, so the newest one taken is remembered. Its erase command is deliberately not here.
struct OneByoneClassicSession: Sendable {
    enum Model: Sendable { case oneByone, eufy }
    private enum History { case notAsked, arriving, over }

    private static let service = "FFF0", fromScale = "FFF4", toScale = "FFF1"
    private static let newestKey = "1byone.lastHistory"

    let model: Model
    let zone: TimeZone
    private var history = History.notAsked
    private var newest = 0
    private var gaveLiveReading = false

    init(model: Model, zone: TimeZone) { self.model = model; self.zone = zone }

    static func isEufy(_ name: String) -> Bool {
        let name = name.lowercased()
        return ["t9146", "t9147", "t9120"].contains { name.contains($0) }
    }

    mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        self = Self(model: model, zone: zone)
        newest = RecordTime.newest(context.saved[Self.newestKey], now: context.now)
        // Kilograms, group 1.
        let mode: [UInt8] = [0xFD, 0x37, 0x00, 0x01, 0, 0, 0, 0, 0, 0]
        return ScaleGattOutput(commands: [
            .subscribe(service: Self.service, characteristic: Self.fromScale),
            write(mode + [Self.xor(mode)]),
            write(clockBytes(context.now)),
        ])
    }

    mutating func received(_ characteristic: String, _ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard characteristic.uppercased() == Self.fromScale else { return ScaleGattOutput() }
        switch bytes {
        case [0xF1, 0x00] where history == .notAsked:
            history = .arriving
            return ScaleGattOutput(commands: [write([0xF2, 0x00])])
        case [0xF2, 0x00] where history == .arriving:
            history = .over
            return ScaleGattOutput()
        default:
            guard let frame = Frame(bytes) else { return ScaleGattOutput() }
            return history == .arriving ? storedRecord(frame, context) : liveWeighIn(frame, context)
        }
    }

    // MARK: Weigh-ins

    private mutating func storedRecord(_ frame: Frame, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard isFinal(frame), let time = frame.date?.unixSeconds(in: zone),
              !RecordTime.isTooFarAhead(time, now: context.now), time > newest else {
            return ScaleGattOutput()
        }
        newest = time
        return ScaleGattOutput(measurements: [reading(frame, time: time, context.user)], save: [Self.newestKey: String(time)])
    }

    /// Also takes a dated frame the scale sent without being asked. It keeps its date, unless that lies ahead: then
    /// the scale's clock is wrong, and the weigh-in is happening now.
    private mutating func liveWeighIn(_ frame: Frame, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard isFinal(frame) else { return ScaleGattOutput(liveKg: frame.weightKg) }
        guard !gaveLiveReading else { return ScaleGattOutput() }
        var time: Int?
        if let date = frame.date {
            guard let taken = date.unixSeconds(in: zone) else { return ScaleGattOutput() }
            time = RecordTime.isTooFarAhead(taken, now: context.now) ? nil : taken
        }
        gaveLiveReading = true
        return ScaleGattOutput(measurements: [reading(frame, time: time, context.user)])
    }

    private func isFinal(_ frame: Frame) -> Bool {
        switch model {
        case .oneByone: frame.date != nil || frame.state == 0x00 || frame.state == 0x36
        case .eufy: frame.state != 0x01 && frame.ohm > 0
        }
    }

    private func reading(_ frame: Frame, time: Int?, _ user: ScaleUser) -> ScaleMeasurement {
        var reading = ScaleMeasurement(weightKg: frame.weightKg)
        reading.timestamp = time.map(RecordTime.date)
        if let person = MiRenphoFormulas.Person(weightKg: frame.weightKg, ohm: frame.ohm, user: user) {
            reading.resistanceOhm = BodyLimits.possible(frame.ohm, StandardImpedance.bodyRange)
            MiRenphoFormulas.oneByoneClassic(person).write(to: &reading)
        }
        return reading
    }

    // MARK: Frames

    private struct Frame {
        let ohm: Double, weightKg: Double, state: UInt8
        /// Stored records only.
        let date: WallClock?

        init?(_ b: [UInt8]) {
            guard b.count >= 11, b[0] == 0xCF, let tenthsOhm = ScaleBytes.u16le(b, 1),
                  let hundredths = ScaleBytes.u16le(b, 3),
                  let kg = BodyLimits.possible(Double(hundredths) / 100, BodyLimits.weightKg) else { return nil }
            ohm = Double(tenthsOhm) / 10
            weightKg = kg
            state = b[9]
            let checked = b[10] == OneByoneClassicSession.xor(b.prefix(10))
            // Bluetooth can join a live frame and the start of its copy into one long message. A stored
            // record can match the check byte by chance, so the copy's first byte has to be there too.
            if b.count >= 18, !(checked && b[11] == 0xCF) {
                date = Self.storedDate(b)
            } else {
                guard checked else { return nil }
                date = nil
            }
        }

        /// Month and day 0 are the scale's way of leaving them out, so they are mended before the check.
        private static func storedDate(_ b: [UInt8]) -> WallClock {
            WallClock(year: Int(b[11]) << 8 | Int(b[12]), month: max(Int(b[13]), 1), day: max(Int(b[14]), 1),
                              hour: Int(b[15]), minute: Int(b[16]), second: Int(b[17]))
        }
    }

    private static func xor(_ bytes: some Sequence<UInt8>) -> UInt8 { bytes.reduce(0, ^) }

    private func write(_ bytes: [UInt8]) -> ScaleGattCommand {
        .write(service: Self.service, characteristic: Self.toScale, bytes: bytes, withResponse: true)
    }

    private func clockBytes(_ now: Date) -> [UInt8] {
        let t = WallClock(now, in: zone)
        return [0xF1] + ScaleNumber.bigEndian16(t.year) + [t.month, t.day, t.hour, t.minute, t.second].map { UInt8(clamping: $0) }
    }
}
