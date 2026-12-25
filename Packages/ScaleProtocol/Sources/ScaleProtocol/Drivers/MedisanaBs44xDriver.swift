import Foundation

/// Medisana BS430, BS440 and BS444. The scale sends its stored weigh-ins as soon as it is given the time, each
/// as a weight followed by a composition, and hangs up by itself. Source: protocol notes.
public struct MedisanaBs44xDriver: ScaleGattDriver {
    public let id = "medisana-bs44x"

    private static let service = "78B2"
    private static let weight = "8A21", composition = "8A22", extra = "8A82", command = "8A81"
    static let epochKey = "epochMode"

    private var model: MedisanaModel?
    private var memory = StandardScaleMemory()
    /// A weight whose composition has not come yet.
    private var waiting: ScaleMeasurement?

    public init() {}

    public var displayName: String { model?.displayName ?? "Medisana BS44x" }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        MedisanaModel(name: ad.name) != nil || ad.serviceUUIDs.contains { ScaleUUID.short($0) == Self.service }
    }

    public mutating func prepare(advertisement ad: ScaleAdvertisement) {
        model = MedisanaModel(name: ad.name) ?? model
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        waiting = nil
        var channels = [Self.composition, Self.weight]
        if context.characteristics.contains(where: { ScaleUUID.short($0) == Self.extra }) { channels.append(Self.extra) }
        var output = ScaleGattOutput(commands: channels.map { .subscribe(service: Self.service, characteristic: $0) })
        // After the subscriptions: this write starts the transfer.
        let seconds = context.now.timeIntervalSince1970 - epoch(context).start
        let time = ScaleNumber.littleEndian32(ScaleNumber.whole(seconds, in: 0...Int(UInt32.max)))
        output.commands.append(.write(service: Self.service, characteristic: Self.command, bytes: [2] + time, withResponse: true))
        return output
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        switch ScaleUUID.short(characteristic) {
        case Self.weight: return weightPacket(bytes, context)
        case Self.composition: return compositionPacket(bytes, context)
        default: return ScaleGattOutput()
        }
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        ScaleGattOutput(measurements: handOver(context))
    }

    private mutating func weightPacket(_ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let weight = ScaleBytes.u16le(bytes, 1), let time = ScaleBytes.u32le(bytes, 5) else { return ScaleGattOutput() }
        // An earlier weight without a composition was a weigh-in of its own.
        var output = ScaleGattOutput(measurements: handOver(context))
        let current = epoch(context)
        let corrected = current.corrected(by: Double(time), now: context.now.timeIntervalSince1970)
        if corrected != current { memory.save(corrected.rawValue, for: Self.epochKey, in: &output) }
        var reading = ScaleMeasurement(weightKg: Double(weight) / 100)
        reading.timestamp = Date(timeIntervalSince1970: corrected.start + Double(time))
        waiting = reading
        return output
    }

    private mutating func compositionPacket(_ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        if bytes.count >= 16 {
            waiting?.bodyFatPercent = Self.tenths(bytes, 8)
            waiting?.waterPercent = Self.tenths(bytes, 10)
            waiting?.musclePercent = Self.tenths(bytes, 12)
            waiting?.boneKg = Self.tenths(bytes, 14)
        }
        return ScaleGattOutput(measurements: handOver(context))
    }

    /// The top four bits hold something else.
    private static func tenths(_ bytes: [UInt8], _ offset: Int) -> Double? {
        ScaleBytes.u16le(bytes, offset).map { Double($0 & 0x0FFF) / 10 }
    }

    private mutating func handOver(_ context: ScaleGattContext) -> [ScaleMeasurement] {
        defer { waiting = nil }
        return waiting.flatMap { StandardScaleReading.checked($0, user: context.user, now: context.now) }.map { [$0] } ?? []
    }

    private func epoch(_ context: ScaleGattContext) -> MedisanaEpoch {
        memory.text(Self.epochKey, context).flatMap(MedisanaEpoch.init(rawValue:)) ?? model?.epoch ?? .unix
    }
}

enum MedisanaModel: Sendable {
    case bs430, bs440

    init?(name: String) {
        let name = name.lowercased()
        if name.hasPrefix("0203b") {
            self = .bs430
        } else if ["013197", "013198", "0202b6"].contains(where: { name.hasPrefix($0) }) {
            self = .bs440
        } else {
            return nil
        }
    }

    var displayName: String { self == .bs430 ? "Medisana BS430" : "Medisana BS444/BS440" }
    var epoch: MedisanaEpoch { self == .bs430 ? .unix : .y2010 }
}

/// Where a scale's clock starts counting. Raw values are the saved ones.
enum MedisanaEpoch: String, Sendable {
    case unix
    case y2010 = "2010"

    /// 1 January 2010, 00:00 UTC.
    private static let start2010 = 1_262_304_000.0
    private static let recent = 90 * RecordTime.secondsPerDay
    private static let year = 365 * RecordTime.secondsPerDay

    var start: Double { self == .unix ? 0 : Self.start2010 }

    /// The clock's start this record proves, or the present choice if it proves nothing.
    func corrected(by time: Double, now: Double) -> MedisanaEpoch {
        let as2010 = time + Self.start2010
        let recentUnix = abs(time - now) <= Self.recent
        let recent2010 = abs(as2010 - now) <= Self.recent
        if recentUnix != recent2010 { return recentUnix ? .unix : .y2010 }
        // These scales did not exist before 2010, and no record comes from the future. A count of less than a
        // year proves nothing: a clock that was never set looks the same with both starts.
        let canBeUnix = time >= Self.start2010
        let canBe2010 = as2010 <= now + Self.recent
        if time < Self.year || canBeUnix == canBe2010 { return self }
        return canBeUnix ? .unix : .y2010
    }
}
