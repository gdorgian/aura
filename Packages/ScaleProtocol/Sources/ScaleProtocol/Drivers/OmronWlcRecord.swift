import Foundation

/// How a model files its weigh-ins. Source: protocol notes, section 7.
struct OmronWlcModel: Equatable {
    let name: String
    let recordSize: Int
    let userStarts: [Int]
    let visceralStep: Double

    static let recordsPerUser = 30

    private static func long(_ name: String) -> OmronWlcModel {
        OmronWlcModel(name: name, recordSize: 48, userStarts: [0x02C0, 0x0890, 0x0E60, 0x1430], visceralStep: 0.5)
    }

    private static func short(_ name: String) -> OmronWlcModel {
        OmronWlcModel(name: name, recordSize: 32, userStarts: [0x02C0, 0x06A0, 0x0A80, 0x0E60], visceralStep: 1)
    }

    private static let byNumber: [String: OmronWlcModel] = [
        "0001000C": long("HBF-702T"), "0001040C": long("HBF-702T"), "00010011": long("KRD-703T"),
        "00010009": short("HBF-227T"), "0001000B": short("HBF-228T"), "0001000D": short("HBF-230T"),
        "00010408": short("HBF-222T"), "00010110": short("BCM-500"), "00010208": short("VIVA"),
    ]

    /// Scales advertise their model number, and the phone may show the plain name after bonding. Nil for anything
    /// else: the same prefix is on blood-pressure monitors, and a wrong layout gives believable but false numbers.
    init?(advertisedName: String) {
        let name = advertisedName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let prefix = "BLESMART_"
        let found = name.hasPrefix(prefix)
            ? Self.byNumber[String(name.dropFirst(prefix.count).prefix(8))]
            : Self.byNumber.values.first { $0.name == name }
        guard let found else { return nil }
        self = found
    }

    private init(name: String, recordSize: Int, userStarts: [Int], visceralStep: Double) {
        self.name = name; self.recordSize = recordSize; self.userStarts = userStarts; self.visceralStep = visceralStep
    }

    func addresses(ofUser user: Int) -> Range<Int> {
        userStarts[user]..<(userStarts[user] + Self.recordsPerUser * recordSize)
    }

    func addresses(ofRecord index: Int, user: Int) -> Range<Int> {
        let start = userStarts[user] + index * recordSize
        return start..<(start + recordSize)
    }
}

enum OmronWlcRecord {
    /// One filed weigh-in, always with its time. Nil for an empty place or an impossible record.
    static func decode(_ bytes: [UInt8], model: OmronWlcModel, timeZone: TimeZone) -> ScaleMeasurement? {
        guard bytes.count >= model.recordSize else { return nil }
        func field(_ offset: Int, _ shift: Int, _ mask: Int) -> Int {
            ((Int(bytes[offset]) << 8 | Int(bytes[offset + 1])) >> shift) & mask
        }
        let weight = field(26, 4, 0xFFF)
        let isErased = bytes.prefix(model.recordSize).allSatisfy { $0 == 0xFF }
        guard !isErased, weight > 0,
              let time = WallClock(year: 2000 + field(6, 0, 0x3F), month: field(10, 0, 0x0F), day: field(12, 11, 0x1F),
                                    hour: field(12, 6, 0x1F), minute: field(8, 0, 0x3F), second: field(12, 0, 0x3F))
                .date(in: timeZone, skippedHour: .oldOffset) else { return nil }
        var reading = ScaleMeasurement(weightKg: Double(weight) / 20)
        reading.timestamp = time
        reading.bodyFatPercent = Double(field(2, 6, 0x3FF)) / 10
        reading.visceralFat = Double(field(2, 0, 0x3F)) * model.visceralStep
        reading.basalMetabolismKcal = Double(field(4, 4, 0xFFF))
        reading.musclePercent = Double(field(6, 6, 0x3FF)) / 10
        BodyLimits.removeImpossible(from: &reading)
        return reading
    }
}
