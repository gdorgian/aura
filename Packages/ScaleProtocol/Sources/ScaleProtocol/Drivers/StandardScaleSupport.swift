import Foundation

/// Values the driver saved, including those the app has been asked to store but may not have stored yet.
struct StandardScaleMemory: Equatable, Sendable {
    /// Saved values can only be overwritten, so this stands for "forgotten".
    static let forgotten = "-1"

    private var recent: [String: String] = [:]

    func text(_ key: String, _ context: ScaleGattContext) -> String? {
        recent[key] ?? context.saved[key]
    }

    /// A negative or unreadable number counts as absent.
    func number(_ key: String, _ context: ScaleGattContext) -> Int? {
        text(key, context).flatMap { Int($0) }.flatMap { $0 < 0 ? nil : $0 }
    }

    mutating func save(_ value: String, for key: String, in output: inout ScaleGattOutput) {
        recent[key] = value
        output.save[key] = value
    }
}

/// What may leave a driver of this group as a reading.
enum StandardScaleReading {
    /// Nil for a weight no person has and for a record dated ahead: it was stored under a wrong clock, so nobody knows
    /// when it was taken. A weigh-in that is known to be live happens now, and only loses that date.
    /// A scale works out its composition from height and age, so without them only the weight is kept.
    static func checked(_ raw: ScaleMeasurement, isLive: Bool = false, user: ScaleUser, now: Date) -> ScaleMeasurement? {
        guard BodyLimits.weightKg.contains(raw.weightKg) else { return nil }
        var reading = raw
        if let date = raw.timestamp, RecordTime.isTooFarAhead(date, now: now) {
            guard isLive else { return nil }
            reading.timestamp = nil
        }
        if !BodyLimits.knowsBody(user) {
            let timestamp = reading.timestamp
            reading = ScaleMeasurement(weightKg: raw.weightKg)
            reading.timestamp = timestamp
        }
        BodyLimits.removeImpossible(from: &reading)
        return reading
    }
}

/// Scales on the Bluetooth standard keep local time without a zone.
enum StandardScaleClock {
    /// Nil for a date that does not exist, which includes year, month or day 0.
    static func date(_ bytes: [UInt8], at offset: Int, timeZone: TimeZone) -> Date? {
        guard let clock = WallClock(bytes, at: offset), (1583...9999).contains(clock.year) else { return nil }
        return clock.date(in: timeZone, skippedHour: .oldOffset)
    }

    /// The Current Time characteristic: ten bytes, no fractions, no reason for the change.
    static func currentTime(_ now: Date, timeZone: TimeZone) -> [UInt8] {
        let clock = WallClock(now, in: timeZone)
        return clock.bytes + [clock.weekdayFromMonday, 0, 0]
    }
}

enum StandardScaleText {
    /// Up to three upper-case ASCII letters or digits. Characters outside ASCII are skipped, accented ones too.
    static func initials(_ name: String) -> String {
        let usable = name.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return String(usable.prefix(3)).uppercased()
    }

    static func withoutAccents(_ text: String) -> String {
        let scalars = text.decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .nonspacingMark }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Latin-1 up to the first zero byte.
    static func latin1(_ bytes: some Sequence<UInt8>) -> String {
        String(bytes.prefix { $0 != 0 }.map { Character(UnicodeScalar($0)) })
    }
}
