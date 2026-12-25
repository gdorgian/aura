import Foundation

/// Names of the values Huawei and Honor drivers keep per scale. Owners' phones already hold them, so the texts stay.
public enum HuaweiKeys {
    public static let address = "huawei.address"
    public static let cak = "huawei.cak"
    public static let c1 = "huawei.c1"
    public static let c2 = "huawei.c2"
    static let userSlot = "huawei.userSlot"
    static let lastWeight = "huawei.lastWeightKg"
    /// The id Aura made up for a scale that has no manager. Kept, so the scale sees the same one each time.
    static let managerId = "huawei.managerId"
}

/// Reads saved texts. The owner or an older version wrote them, so none can be trusted to be well formed.
enum HuaweiSaved {
    /// The slot on the scale, 1 when nothing usable is saved.
    static func userSlot(_ saved: [String: String]) -> Int {
        saved[HuaweiKeys.userSlot].flatMap { Int($0) } ?? 1
    }

    static func lastWeightKg(_ saved: [String: String]) -> Double? {
        guard let text = saved[HuaweiKeys.lastWeight], let kg = Double(text), kg.isFinite, kg > 0 else { return nil }
        return kg
    }

    /// Six bytes in the order the address is displayed. Only the usual separators may stand between the digits.
    static func address(_ text: String?) -> [UInt8]? {
        guard let text else { return nil }
        return HexText.bytes(text.filter { $0 != ":" && $0 != "-" && !$0.isWhitespace }, count: 6)
    }

    /// A 16-byte key. People paste keys with all kinds of separators, so everything but digits is dropped.
    static func key(_ text: String?) -> [UInt8]? {
        guard let text else { return nil }
        return HexText.bytes(text.filter { $0.isASCII && $0.isHexDigit }, count: 16)
    }
}

/// These scales keep local time in the Bluetooth date-time format.
enum HuaweiClock {
    private static var zone: TimeZone { NSTimeZone.default }

    static func message(_ now: Date) -> [UInt8] {
        let clock = WallClock(now, in: zone)
        return clock.bytes + [clock.weekdayFromMonday]
    }

    /// Nil when the bytes are not there or name a moment that does not exist.
    static func date(_ bytes: [UInt8], at start: Int) -> Date? {
        guard let clock = WallClock(bytes, at: start), (2000...9999).contains(clock.year) else { return nil }
        return clock.date(in: zone, skippedHour: .oldOffset)
    }
}
