import Foundation

/// The models that share the WSP protocol. The raw value is the driver id.
enum HuaweiWspModel: String, Sendable {
    case scale3 = "huawei-scale-3"
    case scale3Pro = "huawei-scale-3-pro"
    case scale2Pro = "huawei-scale-2-pro"
    case honorScale2 = "honor-scale-2"
    case general = "huawei-hagrid-wsp"

    var displayName: String {
        switch self {
        case .scale3: "HUAWEI Scale 3"
        case .scale3Pro: "HUAWEI Scale 3 Pro"
        case .scale2Pro: "HUAWEI Scale 2 Pro"
        case .honorScale2: "HONOR Scale 2"
        case .general: "Huawei/Honor WSP Scale"
        }
    }

    /// Searched in this order: full product names before codes, a longer name before one it contains, and the
    /// general codes last, because several models share them.
    private static let texts: [(String, HuaweiWspModel)] = [
        ("HUAWEI SCALE 3 PRO", .scale3Pro), ("HUAWEI SCALE 2 PRO", .scale2Pro),
        ("HUAWEI SCALE 3", .scale3), ("HONOR SCALE 2", .honorScale2),
        ("HAGRID2021-B19", .scale3Pro), ("HAGRID-B29", .scale3Pro), ("M00F", .scale3Pro),
        ("HAGRID-B19", .scale2Pro), ("HAG-B19", .scale2Pro), ("007B", .scale2Pro),
        ("HERM-B19", .scale3), ("HEM-B19", .scale3), ("M00D", .scale3),
        ("LUPIN-B19HN", .honorScale2), ("LUP-B19", .honorScale2), ("N001", .honorScale2),
        ("DOBBY-B19", .general), ("M0CJ", .general),
    ]

    /// The name decides first, then the manufacturer data, then the service data.
    static func recognise(_ ad: ScaleAdvertisement) -> HuaweiWspModel? {
        let raw = ad.manufacturerData.sorted { $0.key < $1.key }.map(\.value)
            + ad.serviceData.sorted { $0.key < $1.key }.map(\.value)
        for text in [ad.name] + raw.map(readable) {
            let capitals = text.uppercased()
            if let found = texts.first(where: { capitals.contains($0.0) }) { return found.1 }
        }
        return nil
    }

    /// The answer to the question for the model id starts with a code of four characters.
    static func fromModelId(_ body: [UInt8]) -> HuaweiWspModel? {
        guard let text = HuaweiWspText.ended(body), let ascii = HuaweiWspText.ascii(text) else { return nil }
        let code = ascii.prefix(4).uppercased()
        return texts.first { $0.0.count == 4 && $0.0 == code }?.1
    }

    /// The model after another one was named. A general code never replaces a known model.
    func replaced(by other: HuaweiWspModel?) -> HuaweiWspModel {
        guard let other, other != .general else { return self }
        return other
    }

    private static func readable(_ bytes: [UInt8]) -> String {
        String(decoding: bytes.map { (0x20...0x7E).contains($0) ? $0 : 0x20 }, as: UTF8.self)
    }
}

enum HuaweiWspText {
    /// The bytes before the first NUL and without spaces at the end. Nil when nothing is left.
    static func ended(_ bytes: some Sequence<UInt8>) -> [UInt8]? {
        var text = Array(bytes.prefix { $0 != 0 })
        while text.last == 0x20 { text.removeLast() }
        return text.isEmpty ? nil : text
    }

    static func ascii(_ bytes: [UInt8]) -> String? {
        bytes.allSatisfy { (0x20...0x7E).contains($0) } ? String(decoding: bytes, as: UTF8.self) : nil
    }
}

/// A live or stored record in the maker's own layout.
struct HuaweiWspRecord: Equatable, Hashable, Sendable {
    let weightKg: Double
    let fatTenths: Int
    let moment: Date?
    let heartRate: Int
    let lowSamples: [Int]
    let highSamples: [Int]

    static func live(_ body: [UInt8]) -> HuaweiWspRecord? {
        body.count == 26 || body.count == 38 ? HuaweiWspRecord(body) : nil
    }

    /// The record, and whether more follow. An older layout ends without the mark, which counts as "more follow".
    static func stored(_ body: [UInt8]) -> (record: HuaweiWspRecord, isLast: Bool)? {
        let size: Int
        switch body.count {
        case 27, 28: size = 26
        case 39, 40: size = 38
        default: return nil
        }
        guard let record = HuaweiWspRecord(Array(body.prefix(size))) else { return nil }
        return (record, body.count == size + 2 && body[size + 1] == 0)
    }

    private init?(_ body: [UInt8]) {
        guard let weight = ScaleBytes.u16le(body, 0), let fat = ScaleBytes.u16le(body, 2),
              let pulse = ScaleBytes.u16le(body, 24) else { return nil }
        weightKg = Double(weight) / 100
        fatTenths = fat
        moment = HuaweiClock.date(body, at: 4)
        heartRate = pulse
        lowSamples = (0..<6).compactMap { ScaleBytes.u16le(body, 12 + $0 * 2) }
        highSamples = (0..<6).compactMap { ScaleBytes.u16le(body, 26 + $0 * 2) }
    }

    func resistanceOhm(_ model: HuaweiWspModel) -> Double? {
        // A Scale 3 always counts in tenths. The others send whole ohms, and tenths from 4000 on.
        if model == .scale3 { return lowSamples.first { $0 > 0 }.map { Double($0) / 10 } }
        return lowSamples.first { (1...39_999).contains($0) }.map { $0 < 4000 ? Double($0) : Double($0) / 10 }
    }

    /// Fat is the scale's own value. The notes do not say that the resistance is that of the whole body, so nothing
    /// is estimated from it.
    func measurement(_ model: HuaweiWspModel, user: ScaleUser) -> ScaleMeasurement {
        var reading = ScaleMeasurement(weightKg: weightKg)
        reading.resistanceOhm = resistanceOhm(model)
        if (1...240).contains(heartRate) { reading.heartRate = heartRate }
        if BodyLimits.knowsBody(user) { reading.bodyFatPercent = BodyLimits.possible(Double(fatTenths) / 10, BodyLimits.fatPercent) }
        return reading
    }
}

/// The two layouts of the Bluetooth SIG that these scales may send without a frame. A record that is cut short or has
/// an impossible date is refused as a whole.
enum HuaweiWspStandardRecord {
    static func weight(_ bytes: [UInt8]) -> ScaleMeasurement? {
        guard let flags = bytes.first, let raw = ScaleBytes.u16le(bytes, 1) else { return nil }
        var fields = Fields(bytes, from: 3)
        var moment: Date?
        if flags & 0x02 != 0 { guard let date = fields.date() else { return nil }; moment = date }
        if flags & 0x04 != 0 { fields.skip(1) }
        if flags & 0x08 != 0 { fields.skip(4) }
        guard fields.isWhole, raw > 0 else { return nil }
        var reading = ScaleMeasurement(weightKg: kilograms(raw, pounds: flags & 0x01 != 0))
        reading.timestamp = moment
        return reading
    }

    static func body(_ bytes: [UInt8], user: ScaleUser) -> ScaleMeasurement? {
        guard let flags = ScaleBytes.u16le(bytes, 0), let fat = ScaleBytes.u16le(bytes, 2) else { return nil }
        func has(_ bit: Int) -> Bool { flags >> bit & 1 != 0 }
        var fields = Fields(bytes, from: 4)
        var moment: Date?
        if has(1) { guard let date = fields.date() else { return nil }; moment = date }
        if has(2) { fields.skip(1) }
        if has(3) { fields.skip(2) }
        let muscle = has(4) ? fields.number() : 0
        for bit in 5...8 where has(bit) { fields.skip(2) }
        let ohmTenths = has(9) ? fields.number() : 0
        let raw = has(10) ? fields.number() : 0
        if has(11) { fields.skip(2) }
        guard fields.isWhole, raw > 0 else { return nil }

        var reading = ScaleMeasurement(weightKg: kilograms(raw, pounds: has(0)))
        reading.timestamp = moment
        if ohmTenths > 0 { reading.resistanceOhm = Double(ohmTenths) / 10 }
        if BodyLimits.knowsBody(user) {
            reading.bodyFatPercent = BodyLimits.possible(Double(fat) / 10, BodyLimits.fatPercent)
            if (1..<1000).contains(muscle) { reading.musclePercent = Double(muscle) / 10 }
        }
        return reading
    }

    private static func kilograms(_ raw: Int, pounds: Bool) -> Double {
        pounds ? Double(raw) * 0.01 * ScaleUnit.kgPerPound : Double(raw) / 200
    }

    /// Walks through the optional fields and remembers whether all of them were there.
    private struct Fields {
        private let bytes: [UInt8]
        private var position: Int
        init(_ bytes: [UInt8], from start: Int) { self.bytes = bytes; position = start }

        var isWhole: Bool { position <= bytes.count }
        mutating func skip(_ count: Int) { position += count }
        mutating func number() -> Int { defer { position += 2 }; return ScaleBytes.u16le(bytes, position) ?? 0 }
        mutating func date() -> Date? { defer { position += 7 }; return HuaweiClock.date(bytes, at: position) }
    }
}
