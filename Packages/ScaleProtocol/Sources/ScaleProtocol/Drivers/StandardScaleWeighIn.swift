import Foundation

/// One Weight Measurement or Body Composition Measurement packet, in kilograms and percent. Zero and the
/// standard's "measurement unsuccessful" are already nil.
struct StandardScalePacket: Equatable, Sendable {
    var isComposition = false
    /// The scale splits this composition over two packets.
    var isSplit = false
    var weightKg: Double?
    var date: Date?
    /// Nil also for the standard's "unknown user".
    var slot: Int?
    var bodyFatPercent: Double?
    var musclePercent: Double?
    var softLeanKg: Double?
    var waterKg: Double?
    var resistanceOhm: Double?

    /// Reads fields one after the other. The flags decide which ones exist, so nothing has a fixed place.
    private struct Reader {
        let bytes: [UInt8]
        var offset = 0
        /// Set by a packet that ends before a field its flags announce.
        var isShort = false

        mutating func skip(_ count: Int) -> Int {
            let start = offset
            offset += count
            if offset > bytes.count { isShort = true }
            return start
        }

        mutating func byte() -> Int {
            let at = skip(1)
            return isShort ? 0 : Int(bytes[at])
        }

        mutating func u16() -> Int { ScaleBytes.u16le(bytes, skip(2)) ?? 0 }

        mutating func date(_ timeZone: TimeZone) -> Date? {
            StandardScaleClock.date(bytes, at: skip(7), timeZone: timeZone)
        }

        mutating func slot() -> Int? {
            let slot = byte()
            return slot == 0xFF ? nil : slot
        }
    }

    private static let unsuccessful = 0xFFFF

    private static func mass(_ raw: Int, pounds: Bool) -> Double? {
        guard raw > 0, raw != unsuccessful else { return nil }
        return pounds ? Double(raw) * ScaleUnit.kgPerPound / 100 : Double(raw) / 200
    }

    private static func tenths(_ raw: Int) -> Double? {
        raw > 0 && raw != unsuccessful ? Double(raw) / 10 : nil
    }

    /// 2A9D of the Weight Scale service.
    static func weight(_ bytes: [UInt8], timeZone: TimeZone) -> StandardScalePacket? {
        var reader = Reader(bytes: bytes)
        let flags = reader.byte()
        var packet = StandardScalePacket()
        packet.weightKg = mass(reader.u16(), pounds: flags & 0x01 != 0)
        if flags & 0x02 != 0 { packet.date = reader.date(timeZone) }
        if flags & 0x04 != 0 { packet.slot = reader.slot() }
        if flags & 0x08 != 0 { _ = reader.skip(4) } // BMI and height
        return reader.isShort ? nil : packet
    }

    /// 2A9C of the Body Composition service.
    static func composition(_ bytes: [UInt8], timeZone: TimeZone) -> StandardScalePacket? {
        var reader = Reader(bytes: bytes)
        let flags = reader.u16()
        func has(_ bit: Int) -> Bool { flags & bit != 0 }
        let pounds = has(0x0001)
        var packet = StandardScalePacket(isComposition: true, isSplit: has(0x1000))
        packet.bodyFatPercent = tenths(reader.u16())
        if has(0x0002) { packet.date = reader.date(timeZone) }
        if has(0x0004) { packet.slot = reader.slot() }
        if has(0x0008) { _ = reader.skip(2) } // basal metabolism
        if has(0x0010) { packet.musclePercent = tenths(reader.u16()) }
        if has(0x0020) { _ = reader.skip(2) } // muscle mass
        if has(0x0040) { _ = reader.skip(2) } // fat-free mass
        if has(0x0080) { packet.softLeanKg = mass(reader.u16(), pounds: pounds) }
        if has(0x0100) { packet.waterKg = mass(reader.u16(), pounds: pounds) }
        if has(0x0200) { packet.resistanceOhm = tenths(reader.u16()) }
        if has(0x0400) { packet.weightKg = mass(reader.u16(), pounds: pounds) }
        if has(0x0800) { _ = reader.skip(2) } // height
        return reader.isShort ? nil : packet
    }
}

/// The packets of one person stepping on once: a weight, a composition of one or two packets, or both.
struct StandardScaleWeighIn: Equatable, Sendable {
    private var packets: [StandardScalePacket] = []

    var isEmpty: Bool { packets.isEmpty }

    private var compositions: [StandardScalePacket] { packets.filter(\.isComposition) }

    /// The first packet that has a value wins.
    private func first<Value>(_ field: KeyPath<StandardScalePacket, Value?>) -> Value? {
        packets.lazy.compactMap { $0[keyPath: field] }.first
    }

    mutating func add(_ packet: StandardScalePacket) { packets.append(packet) }

    /// False when the packet can only be the start of the next weigh-in.
    func belongs(_ packet: StandardScalePacket) -> Bool {
        guard !isEmpty else { return true }
        if let mine = first(\.slot), let other = packet.slot, mine != other { return false }
        guard packet.isComposition else { return !packets.contains { !$0.isComposition } }
        guard let earlier = compositions.first else { return true }
        guard compositions.count == 1 else { return false }
        // Two whole compositions with a weight each are two weigh-ins.
        return earlier.isSplit || packet.isSplit || earlier.weightKg == nil || packet.weightKg == nil
    }

    /// Nothing more can be expected, so there is no need to wait.
    var isComplete: Bool {
        let missesSecondHalf = compositions.count == 1 && compositions[0].isSplit
        return packets.count > 1 && first(\.weightKg) != nil && !missesSecondHalf
    }

    func isSomeoneElse(than slot: Int?) -> Bool {
        guard let slot else { return false }
        return packets.contains { $0.slot != nil && $0.slot != slot }
    }

    var reading: ScaleMeasurement? {
        guard let weight = first(\.weightKg) else { return nil }
        var reading = ScaleMeasurement(weightKg: weight)
        reading.timestamp = first(\.date)
        reading.bodyFatPercent = BodyLimits.possible(first(\.bodyFatPercent), BodyLimits.fatPercent)
        reading.musclePercent = first(\.musclePercent)
        reading.resistanceOhm = first(\.resistanceOhm)
        reading.waterPercent = first(\.waterKg).map { 100 * $0 / weight }
        // Without a soft lean mass the scale did no real analysis, whatever body fat it sends. Lean mass is
        // soft lean mass plus bone by definition, which gives the bone.
        if let fat = reading.bodyFatPercent, let softLean = first(\.softLeanKg) {
            let lean = weight * (1 - fat / 100)
            reading.fatFreeMassKg = lean
            reading.boneKg = lean - softLean
        }
        return reading
    }
}
