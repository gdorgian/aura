import Foundation

/// The dates of fasts kept by calendar: Ramadan, and the fasts of the Orthodox and the Catholic church
/// (24 Dec 2026). Dates only; how a fast is kept is the wearer's own matter.
///
/// - Ramadan: the Umm al-Qura calendar, moved by a day where a country saw the moon on another evening.
/// - Orthodox: Great Lent and Holy Week from 48 days before Pascha, the Apostles' fast from the second Monday after
///   Pentecost to 28 June, 1 to 14 August, 15 November to 24 December, 5 January, 29 August, 14 September, and
///   Wednesdays and Fridays outside the fast-free weeks (OCA, "Fasting and Fast-Free Seasons of the Church"). The old
///   calendar keeps the fixed dates 13 days later; Pascha is the same.
/// - Catholic: Ash Wednesday, the Fridays of Lent and Good Friday (Code of Canon Law, can. 1251).
public enum FastCalendar: String, CaseIterable, Codable, Sendable {
    case ramadan, orthodox, orthodoxOld, catholic

    public enum Fast: String, Sendable {
        case ramadan, greatLent, apostles, dormition, nativity
        case theophanyEve, beheading, cross, wednesday, friday
        case ashWednesday, lentFriday, goodFriday
    }

    /// A fast and the days it spans, as "yyyy-MM-dd".
    public struct Period: Equatable, Sendable {
        public var fast: Fast
        public var first: String
        public var last: String
        public var days: Int
        /// Which day of it was asked about, from 1.
        public var day: Int
    }

    /// The fast on `day`, or nil when it is no fast day. `shift`: days Ramadan is moved by, -1 to 1.
    public func fast(on day: String, shift: Int = 0) -> Period? {
        guard let n = Self.number(day), let hit = span(n, shift: shift) else { return nil }
        return Period(fast: hit.fast, first: Self.key(hit.days.lowerBound), last: Self.key(hit.days.upperBound),
                      days: hit.days.count, day: n - hit.days.lowerBound + 1)
    }

    /// The next fast that starts after `day`. The weekly Wednesdays and Fridays are left out.
    public func next(after day: String, shift: Int = 0) -> Period? {
        guard let n = Self.number(day) else { return nil }
        for d in (n + 1)...(n + 400) {
            guard let hit = span(d, shift: shift), hit.days.lowerBound == d, hit.fast != .wednesday, hit.fast != .friday else { continue }
            return Period(fast: hit.fast, first: Self.key(d), last: Self.key(hit.days.upperBound), days: hit.days.count, day: 1)
        }
        return nil
    }

    // MARK: Rules

    private func span(_ n: Int, shift: Int) -> (fast: Fast, days: ClosedRange<Int>)? {
        switch self {
        case .ramadan: Self.ramadan(n - min(1, max(-1, shift))).map { (.ramadan, ($0.lowerBound + min(1, max(-1, shift)))...($0.upperBound + min(1, max(-1, shift)))) }
        case .orthodox: Self.orthodox(n, late: 0)
        case .orthodoxOld: Self.orthodox(n, late: 13)
        case .catholic: Self.catholic(n)
        }
    }

    private static let islamic: Calendar = {
        var c = Calendar(identifier: .islamicUmmAlQura)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private static func ramadan(_ n: Int) -> ClosedRange<Int>? {
        let date = Date(timeIntervalSince1970: Double(n) * 86_400 + 43_200)
        guard islamic.component(.month, from: date) == 9, let length = islamic.range(of: .day, in: .month, for: date)?.count else { return nil }
        let first = n - islamic.component(.day, from: date) + 1
        return first...(first + length - 1)
    }

    /// `late`: days the fixed dates fall later on the old calendar.
    private static func orthodox(_ n: Int, late: Int) -> (fast: Fast, days: ClosedRange<Int>)? {
        let year = civil(n).y, pascha = pascha(year)
        // The fixed dates by their own calendar.
        let own = civil(n - late)
        func fixed(_ m: Int, _ d: Int) -> Int { number(own.y, m, d) + late }
        func within(_ fast: Fast, _ first: Int, _ last: Int) -> (fast: Fast, days: ClosedRange<Int>)? {
            first <= last && (first...last).contains(n) ? (fast, first...last) : nil
        }
        if let hit = within(.greatLent, pascha - 48, pascha - 1)
            ?? within(.apostles, pascha + 57, fixed(6, 28))
            ?? within(.dormition, fixed(8, 1), fixed(8, 14))
            ?? within(.nativity, fixed(11, 15), fixed(12, 24))
            ?? within(.theophanyEve, fixed(1, 5), fixed(1, 5))
            ?? within(.beheading, fixed(8, 29), fixed(8, 29))
            ?? within(.cross, fixed(9, 14), fixed(9, 14)) { return hit }
        // The week of the Publican and the Pharisee, the week before Lent, Bright Week and the week after Pentecost.
        let free = [pascha - 70...pascha - 64, pascha - 55...pascha - 49, pascha...pascha + 6, pascha + 49...pascha + 55]
        guard !free.contains(where: { $0.contains(n) }),
              !(own.m == 12 && own.d >= 25), !(own.m == 1 && own.d <= 6) else { return nil }
        switch weekday(n) {
        case 3: return (.wednesday, n...n)
        case 5: return (.friday, n...n)
        default: return nil
        }
    }

    private static func catholic(_ n: Int) -> (fast: Fast, days: ClosedRange<Int>)? {
        let easter = easter(civil(n).y)
        if n == easter - 46 { return (.ashWednesday, n...n) }
        if n == easter - 2 { return (.goodFriday, n...n) }
        return n > easter - 46 && n < easter && weekday(n) == 5 ? (.lentFriday, n...n) : nil
    }

    // MARK: Easter

    /// Orthodox Pascha: the Julian reckoning (Meeus), 13 days later in today's calendar until 2099.
    static func pascha(_ y: Int) -> Int {
        let d = (19 * (y % 19) + 15) % 30
        let e = (2 * (y % 4) + 4 * (y % 7) - d + 34) % 7
        return number(y, (d + e + 114) / 31, (d + e + 114) % 31 + 1) + 13
    }

    /// Western Easter (the anonymous Gregorian method, Meeus).
    static func easter(_ y: Int) -> Int {
        let a = y % 19, b = y / 100, c = y % 100
        let h = (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30
        let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
        let m = (a + 11 * h + 22 * l) / 451
        return number(y, (h + l - 7 * m + 114) / 31, (h + l - 7 * m + 114) % 31 + 1)
    }

    // MARK: Days as numbers

    private static let gregorian: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func number(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let date = gregorian.date(from: DateComponents(year: y, month: m, day: d))!
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }
    static func number(_ key: String) -> Int? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 && (1...12).contains(p[1]) && (1...31).contains(p[2]) ? number(p[0], p[1], p[2]) : nil
    }
    private static func civil(_ n: Int) -> (y: Int, m: Int, d: Int) {
        let c = gregorian.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(n) * 86_400))
        return (c.year!, c.month!, c.day!)
    }
    static func key(_ n: Int) -> String {
        let c = civil(n)
        return String(format: "%04d-%02d-%02d", c.y, c.m, c.d)
    }
    /// 0 is Sunday; 1 January 1970 was a Thursday.
    private static func weekday(_ n: Int) -> Int { ((n + 4) % 7 + 7) % 7 }
}
