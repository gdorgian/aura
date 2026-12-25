import Foundation

/// Xiaomi Mi Scale (weight only) and Mi Body Composition Scale, from the protocol notes. Both keep their
/// weigh-ins and hand them over on one characteristic. Records name no person, so on a shared scale the app
/// has to ask whose they are.
public struct MiScaleDriver: ScaleGattDriver {
    public let id = "mi-scale"
    public let displayName = "Xiaomi Mi Scale"

    private enum Model { case weightOnly, composition }

    private static let history = "00002A2F-0000-3512-2118-0009AF100700"
    private static let clock = "2A2B", liveWeight = "2A9D", liveComposition = "2A9C"
    private static let idKey = "mi-scale.historyId", newestKey = "mi-scale.lastImported"
    private static let aheadKey = "mi-scale.lastAhead"
    /// Above this the number is no body's resistance.
    private static let highestOhm = 3000

    private let zone: TimeZone
    private let fixedHistoryId: Int?

    private var model = Model.weightOnly
    private var hasHistory = false
    private var historyId = 0
    private var scaleAnswered = false
    private var askedForAll = false
    /// After the end mark the history characteristic brings live weigh-ins only.
    private var storedAreOver = false
    /// Rest of a 10-byte record whose end has not come yet.
    private var pending: [UInt8] = []
    private var newest = 0
    /// The scale's own times of live weigh-ins that were dated ahead, so that none is given twice.
    private var ahead: [Int] = []
    /// Weight of the last record, if it was taken in this connection and had no resistance.
    private var incompleteKg: Double?

    public init() { self.init(zone: .current) }

    init(zone: TimeZone, historyId: Int? = nil) {
        self.zone = zone
        fixedHistoryId = historyId
    }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        let name = ad.name.uppercased()
        return name.hasPrefix("MIBCS") || name.hasPrefix("MIBFS") || name.hasPrefix("MI_SCALE") || name == "MI SCALE2"
    }

    // MARK: Conversation

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        self = Self(zone: zone, historyId: fixedHistoryId)
        let found = Set(context.characteristics.map { $0.uppercased() })
        guard !found.isDisjoint(with: [Self.history, Self.clock, Self.liveWeight, Self.liveComposition]) else {
            return ScaleGattOutput(finished: true)
        }
        model = found.contains(Self.liveComposition) ? .composition : .weightOnly
        hasHistory = found.contains(Self.history)
        newest = RecordTime.newest(context.saved[Self.newestKey], now: context.now)
        ahead = RecordTime.given(context.saved[Self.aheadKey])

        var out = ScaleGattOutput()
        loadHistoryId(context, &out)
        if found.contains(Self.clock) { out.commands.append(write(Self.clock, clockBytes(context.now))) }
        let listenToWeight = model == .weightOnly && found.contains(Self.liveWeight)
        guard hasHistory else {
            if listenToWeight { out.commands.append(subscribe(Self.liveWeight)) }
            return out
        }
        // Listening must be on before the start command, or records are lost.
        switch model {
        case .weightOnly:
            out.commands += [switchOnTransfer, subscribe(Self.history)]
            if listenToWeight { out.commands.append(subscribe(Self.liveWeight)) }
        case .composition:
            out.commands += [subscribe(Self.history), switchOnTransfer]
        }
        out.commands += [historyCommand([0x01, 0xFF, 0xFF] + idBytes), startSending]
        out.wakeAfter = 1
        return out
    }

    /// Some firmware ignores the request for new records and answers only the one for all of them.
    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        guard hasHistory, !scaleAnswered, !askedForAll else { return ScaleGattOutput() }
        askedForAll = true
        return ScaleGattOutput(commands: [switchOnTransfer, historyCommand([0x01, 0x00, 0x00] + idBytes), startSending])
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        var out = ScaleGattOutput()
        switch characteristic.uppercased() {
        case Self.history where hasHistory:
            receiveHistory(bytes, context, &out)
        case Self.liveWeight where model == .weightOnly && bytes.count == 10:
            takeWeightRecord(bytes, isLive: true, context, &out)
        default:
            break
        }
        return out
    }

    private mutating func receiveHistory(_ bytes: [UInt8], _ context: ScaleGattContext, _ out: inout ScaleGattOutput) {
        if bytes == [0x03] {
            scaleAnswered = true
            storedAreOver = true
            pending = []
            // The id's reading position moves only once the transfer is confirmed.
            out.commands += [historyCommand([0x03]), historyCommand([0x04, 0xFF, 0xFF] + idBytes)]
        } else if bytes.count >= 6, bytes[0] == 0x01 {
            guard bytes[2] == bytes[3], bytes[2] == 0x00 || bytes[2] == 0xFF else { return }
            scaleAnswered = true
            storedAreOver = false
            pending = []
        } else if bytes.count == 13 || bytes.count == 26 {
            for start in stride(from: 0, to: bytes.count, by: 13) {
                takeCompositionRecord(Array(bytes[start..<start + 13]), context, &out)
            }
        } else if bytes.count >= 2 {
            pending += bytes
            while pending.count >= 10 {
                takeWeightRecord(Array(pending.prefix(10)), isLive: storedAreOver, context, &out)
                pending.removeFirst(10)
            }
        }
    }

    // MARK: Records

    private mutating func takeCompositionRecord(_ b: [UInt8], _ context: ScaleGattContext, _ out: inout ScaleGattOutput) {
        let settled = b[1] & 0x20 != 0, steppedOff = b[1] & 0x80 != 0
        guard !steppedOff, let raw = ScaleBytes.u16le(b, 11), raw > 0 else { return }
        let weight = kilograms(raw, pounds: b[0] & 0x01 != 0)
        guard settled else {
            out.liveKg = weight
            return
        }
        guard let time = time(b, yearAt: 2) else { return }
        let ohm = b[1] & 0x02 != 0 ? ScaleBytes.u16le(b, 9) ?? 0 : 0
        take(weight, ohm: ohm, time: time, isLive: storedAreOver, context, &out)
    }

    private mutating func takeWeightRecord(_ b: [UInt8], isLive: Bool, _ context: ScaleGattContext, _ out: inout ScaleGattOutput) {
        let settled = b[0] & 0x20 != 0, steppedOff = b[0] & 0x80 != 0
        guard settled, !steppedOff, let raw = ScaleBytes.u16le(b, 1), raw > 0, let time = time(b, yearAt: 3) else { return }
        // No check byte protects these records.
        guard Double(time) >= context.now.timeIntervalSince1970 - RecordTime.greatestAge else { return }
        take(kilograms(raw, pounds: b[0] & 0x01 != 0), ohm: 0, time: time, isLive: isLive, context, &out)
    }

    private mutating func take(_ weight: Double, ohm: Int, time: Int, isLive: Bool,
                               _ context: ScaleGattContext, _ out: inout ScaleGattOutput) {
        let isAhead = RecordTime.isTooFarAhead(time, now: context.now)
        guard isLive || !isAhead else { return }
        var reading = ScaleMeasurement(weightKg: weight)
        // A live weigh-in happens now, whatever the scale's clock says.
        reading.timestamp = isAhead ? nil : RecordTime.date(time)
        if ohm <= Self.highestOhm,
           let person = MiRenphoFormulas.Person(weightKg: weight, ohm: Double(ohm), user: context.user) {
            reading.resistanceOhm = Double(ohm)
            MiRenphoFormulas.xiaomi(person).write(to: &reading)
        }
        // The weight can settle first and the same minute's full record follow a moment later. Another
        // weight in that minute is another person's.
        let completesLast = time == (isAhead ? ahead.last : newest) && incompleteKg == weight && reading.resistanceOhm != nil
        guard completesLast || (!ahead.contains(time) && (isAhead || time > newest)) else { return }
        // A date ahead must not become the newest one: it would hold back every true date until then.
        if !isAhead {
            newest = time
            out.save[Self.newestKey] = String(time)
        } else if !completesLast {
            ahead.append(time)
            out.save[Self.aheadKey] = RecordTime.text(given: ahead)
        }
        incompleteKg = reading.resistanceOhm == nil ? weight : nil
        out.measurements.append(reading)
    }

    /// Catty come in 0.01 steps of half a kilogram, which is the same number as the 0.005 kg steps of the
    /// kilogram setting. Only pounds need another factor.
    private func kilograms(_ raw: Int, pounds: Bool) -> Double {
        pounds ? Double(raw) / 100 * ScaleUnit.kgPerPound : Double(raw) / 200
    }

    /// Seconds count as 0: saved times were made that way.
    private func time(_ b: [UInt8], yearAt i: Int) -> Int? {
        guard var clock = WallClock(b, at: i) else { return nil }
        clock.second = 0
        return clock.unixSeconds(in: zone)
    }

    // MARK: Commands

    /// The scale keeps one reading position per id, so this phone needs an id no other app uses.
    private mutating func loadHistoryId(_ context: ScaleGattContext, _ out: inout ScaleGattOutput) {
        let allowed = 1...65_534
        if let saved = ScaleNumber.saved(context.saved[Self.idKey], in: allowed) {
            historyId = saved
        } else {
            historyId = fixedHistoryId ?? Int.random(in: allowed)
            out.save[Self.idKey] = String(historyId)
        }
    }

    private var idBytes: [UInt8] { ScaleNumber.bigEndian16(historyId) }
    private var service: String { model == .composition ? "181B" : "181D" }
    private var switchOnTransfer: ScaleGattCommand { historyCommand([0x01, 0x96, 0x8A, 0xBD, 0x62]) }
    private var startSending: ScaleGattCommand { historyCommand([0x02]) }

    private func historyCommand(_ bytes: [UInt8]) -> ScaleGattCommand { write(Self.history, bytes) }

    private func subscribe(_ characteristic: String) -> ScaleGattCommand {
        .subscribe(service: service, characteristic: characteristic)
    }

    private func write(_ characteristic: String, _ bytes: [UInt8]) -> ScaleGattCommand {
        .write(service: service, characteristic: characteristic, bytes: bytes, withResponse: true)
    }

    private func clockBytes(_ now: Date) -> [UInt8] {
        // Weekday and fraction not given; the last byte says that the clock was set by hand.
        WallClock(now, in: zone).bytes + [0, 0, 1]
    }
}
