import Foundation

/// A date and time as a scale's own clock shows it: Gregorian, no zone, no daylight-saving mark. Worked out from the
/// zone's offsets instead of `Calendar`, so that impossible fields never roll over (30 February is not 2 March) and
/// every platform treats clock changes alike.
struct WallClock: Equatable, Sendable {
    /// What a time means that the clocks jumped over in spring.
    enum SkippedHour {
        /// Such a time does not exist.
        case refused
        /// The scale's clock did not jump, so the offset before the change gives the true moment.
        case oldOffset
    }

    var year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int

    init(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) {
        self.year = year; self.month = month; self.day = day
        self.hour = hour; self.minute = minute; self.second = second
    }

    /// The wall clock at `date`, fraction of a second dropped.
    init(_ date: Date, in zone: TimeZone) {
        let local = ScaleNumber.whole(date.timeIntervalSince1970.rounded(.down)) + zone.secondsFromGMT(for: date)
        let days = local.floorDivided(by: 86_400)
        let clock = local - days * 86_400
        let (y, m, d) = Self.civilDate(daysSince1970: days)
        self.init(year: y, month: m, day: d, hour: clock / 3600, minute: clock / 60 % 60, second: clock % 60)
    }

    /// The seven bytes of the Bluetooth date-time format: year low byte first, month, day, hour, minute, second.
    /// Nil when they are not all there.
    init?(_ bytes: [UInt8], at start: Int) {
        guard let year = ScaleBytes.u16le(bytes, start), start + 6 < bytes.count else { return nil }
        let rest = bytes[(start + 2)...(start + 6)].map { Int($0) }
        self.init(year: year, month: rest[0], day: rest[1], hour: rest[2], minute: rest[3], second: rest[4])
    }

    /// The same seven bytes.
    var bytes: [UInt8] {
        ScaleNumber.littleEndian16(year) + [month, day, hour, minute, second].map { UInt8(clamping: $0) }
    }

    /// 0 is Sunday. 1 January 1970 was a Thursday.
    var weekday: Int {
        let shifted = Self.daysSince1970(year, month, day) + 4
        return shifted - shifted.floorDivided(by: 7) * 7
    }

    /// 1 is Monday and 7 is Sunday, as in the Bluetooth Current Time characteristic.
    var weekdayFromMonday: UInt8 { UInt8(weekday == 0 ? 7 : weekday) }

    /// Nil when the calendar has no such time. A time that occurs twice in autumn means the first one.
    func unixSeconds(in zone: TimeZone, skippedHour: SkippedHour = .refused) -> Int? {
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let days = Self.daysSince1970(year, month, day)
        guard Self.civilDate(daysSince1970: days) == (year, month, day) else { return nil }
        let asIfUTC = days * 86_400 + hour * 3600 + minute * 60 + second
        // The zone's offset a day before and a day after covers both sides of a clock change.
        let before = asIfUTC - Self.offset(of: zone, at: asIfUTC - 86_400)
        let after = asIfUTC - Self.offset(of: zone, at: asIfUTC + 86_400)
        let real = [before, after].filter { $0 + Self.offset(of: zone, at: $0) == asIfUTC }
        return real.min() ?? (skippedHour == .oldOffset ? before : nil)
    }

    func date(in zone: TimeZone, skippedHour: SkippedHour = .refused) -> Date? {
        unixSeconds(in: zone, skippedHour: skippedHour).map(RecordTime.date)
    }

    static func offset(of zone: TimeZone, at unixSeconds: Int) -> Int {
        zone.secondsFromGMT(for: RecordTime.date(unixSeconds))
    }

    // Years are counted from March, which puts the leap day at the end.
    private static func daysSince1970(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month > 2 ? year : year - 1
        let monthFromMarch = (month + 9) % 12
        let leapDays = y.floorDivided(by: 4) - y.floorDivided(by: 100) + y.floorDivided(by: 400)
        return y * 365 + leapDays + (monthFromMarch * 153 + 2) / 5 + day - 1 - 719_468
    }

    private static func civilDate(daysSince1970 days: Int) -> (Int, Int, Int) {
        // The estimate from the mean year length is at most one year off.
        var y = ((days + 719_468) * 400).floorDivided(by: 146_097)
        if daysSince1970(y + 1, 3, 1) <= days { y += 1 }
        if daysSince1970(y, 3, 1) > days { y -= 1 }
        let dayOfYear = days - daysSince1970(y, 3, 1)
        let monthFromMarch = (dayOfYear * 5 + 2) / 153
        let day = dayOfYear - (monthFromMarch * 153 + 2) / 5 + 1
        let month = monthFromMarch < 10 ? monthFromMarch + 3 : monthFromMarch - 9
        return (month > 2 ? y : y + 1, month, day)
    }
}

fileprivate extension Int {
    func floorDivided(by divisor: Int) -> Int {
        let quotient = self / divisor
        return self % divisor < 0 ? quotient - 1 : quotient
    }
}

/// The time a stored record carries.
enum RecordTime {
    static let secondsPerDay = 86_400.0
    /// Older than twenty years means a damaged date or a clock that was never set.
    static let greatestAge = 20 * 365.25 * secondsPerDay

    static func date(_ unixSeconds: Int) -> Date { Date(timeIntervalSince1970: Double(unixSeconds)) }

    /// A scale with a wrong clock can date a record years ahead. Such a time must neither be shown as the
    /// present weigh-in nor become the newest one, or it would block every later record.
    static func isTooFarAhead(_ moment: Date, now: Date) -> Bool { moment.timeIntervalSince(now) > secondsPerDay }

    /// Live weigh-ins that were given without moving the date of the newest one. The scale can send its stored copies
    /// of them much later, so their times are saved. Fifty are enough: a scale keeps fewer.
    static func given(_ text: String?) -> [Int] { (text ?? "").split(separator: ",").compactMap { Int($0) } }

    static func text(given times: [Int]) -> String { times.suffix(50).map(String.init).joined(separator: ",") }

    static func isTooFarAhead(_ unixSeconds: Int, now: Date) -> Bool { isTooFarAhead(date(unixSeconds), now: now) }

    /// The newest record already taken, as saved, so that a replay gives nothing new. 0 when nothing usable is
    /// saved, which includes a time left behind by such a clock.
    static func newest(_ text: String?, now: Date) -> Int {
        guard let saved = ScaleNumber.saved(text, in: 0...Int.max), !isTooFarAhead(saved, now: now) else { return 0 }
        return saved
    }
}
