import Foundation

/// Sober: the pure maths behind a quit counter. A counter runs from its quit time; a slip that
/// starts the count again cuts it into clean stretches. Milestones follow the schedule quit apps share: quick early
/// wins, then wider gaps, then every year.
public enum SoberMath {
    public static let day = 86_400

    /// Milestones in days: 24 h, 3 d, 1 w, 2 w, 30 d, 60 d, 90 d, 6 mo, 1 y; then each year.
    public static let schedule = [1, 3, 7, 14, 30, 60, 90, 180, 365]

    // MARK: When

    /// When a count from `since` reaches a milestone. Up to 180 days it is that many times 24 hours. A year is a calendar
    /// year: the same month, day and time in the wearer's time zone; from 29 February, 28 February in a year without one.
    /// 365 × n stays the milestone's name, whatever the years' real length. The months are the Gregorian ones for every
    /// wearer, since a year of another calendar can be shorter than the 365 lines of its chip.
    public static func date(of milestone: Int, since: Int, calendar: Calendar = .current) -> Int {
        let plain = since + milestone * day
        guard milestone >= 365 else { return plain }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian.date(byAdding: .year, value: milestone / 365, to: Date(timeIntervalSince1970: TimeInterval(since)))
            .map { Int($0.timeIntervalSince1970.rounded()) } ?? plain
    }

    /// Whole calendar years from `since` to `now`.
    public static func years(since: Int, now: Int, calendar: Calendar = .current) -> Int {
        // Never fewer than the real count: a year has at least 365 days, less an hour when the clocks change.
        var years = max(0, now - since + day) / (365 * day)
        while years > 0, date(of: years * 365, since: since, calendar: calendar) > now { years -= 1 }
        return years
    }

    /// Every milestone a count from `since` has reached by `now`, in order.
    public static func reached(since: Int, now: Int, calendar: Calendar = .current) -> [Int] {
        let years = SoberMath.years(since: since, now: now, calendar: calendar)
        return schedule.filter { $0 < 365 && since + $0 * day <= now } + (years > 0 ? (1...years).map { $0 * 365 } : [])
    }

    /// The milestone ahead of a count from `since`.
    public static func next(since: Int, now: Int, calendar: Calendar = .current) -> Int {
        let days = max(0, now - since) / day
        return schedule.first { $0 < 365 && $0 > days } ?? (years(since: since, now: now, calendar: calendar) + 1) * 365
    }

    /// The share of the way from the last milestone to the next, 0…1, for a ring.
    public static func toNext(since: Int, now: Int, calendar: Calendar = .current) -> Double {
        let from = reached(since: since, now: now, calendar: calendar).last.map { date(of: $0, since: since, calendar: calendar) } ?? since
        let to = date(of: next(since: since, now: now, calendar: calendar), since: since, calendar: calendar)
        return min(1, max(0, Double(now - from) / Double(max(1, to - from))))
    }

    /// The Sober dial. One line for each day up to the next milestone: the days done lit, today's growing. From a year on
    /// it is a closed face of 365 lines that counts the year under way, and the lines bend a little more each year.
    public struct Dial: Equatable, Sendable {
        /// Lines on the face.
        public let lines: Int
        /// Whole days done on this face: since the last anniversary from a year on. The last day of a leap year has no
        /// line of its own, so every line is lit then and nothing grows.
        public let done: Int
        /// How far today's line has grown, 0…1.
        public let growing: Double
        /// Short marks between two lines while the face has few of them: one an hour up to three days, then fewer.
        public let marksPerDay: Int
        /// Whole years, 0 before the first.
        public let years: Int
        /// A line's width in points on a 236 pt dial: 3 up to 30 lines, 0.7 at 365.
        public var width: Double { lines <= 30 ? 3 : max(0.7, 3 * pow(30 / Double(lines), 0.582)) }

        public init(since: Int, now: Int, calendar: Calendar = .current) {
            years = SoberMath.years(since: since, now: now, calendar: calendar)
            lines = years > 0 ? 365 : SoberMath.next(since: since, now: now, calendar: calendar)
            let from = years > 0 ? SoberMath.date(of: years * 365, since: since, calendar: calendar) : since
            let seconds = max(0, now - from)
            done = min(lines, seconds / SoberMath.day)
            growing = done == lines ? 0 : Double(seconds % SoberMath.day) / Double(SoberMath.day)
            marksPerDay = switch lines { case ...3: 24; case ...7: 8; case ...14: 4; default: 0 }
        }

        /// The face of a chip in its moment: exactly its own lines, every one lit.
        public init(struck chip: SoberChip) {
            years = chip.years
            lines = chip.lines
            done = chip.lines
            growing = 0
            marksPerDay = 0
        }
    }

    /// What a daily amount comes to over `seconds` (money at the wearer's own price, minutes of their own time).
    public static func saved(perDay: Double, seconds: Int) -> Double {
        max(0, perDay) * Double(max(0, seconds)) / Double(day)
    }

    /// One clean stretch, unix seconds.
    public struct Stretch: Equatable, Sendable {
        public let from: Int
        public let to: Int
        public init(from: Int, to: Int) { self.from = from; self.to = to }
        public var seconds: Int { max(0, to - from) }
        public var days: Int { seconds / SoberMath.day }
    }

    /// A counter's clean stretches: from its start to each reset, and from the last reset to its end (or `now`).
    /// Resets outside the counter are ignored.
    public static func stretches(start: Int, end: Int?, resets: [Int], now: Int) -> [Stretch] {
        let stop = min(end ?? now, now)
        guard stop > start else { return [] }
        var out: [Stretch] = []
        var from = start
        for t in resets.sorted() where t > start && t < stop {
            out.append(Stretch(from: from, to: t))
            from = t
        }
        out.append(Stretch(from: from, to: stop))
        return out
    }

    /// Each whole day of every stretch, dated when it was completed: the progression's events for a best run, so a
    /// tier keeps the real date it was reached. A count of 365 × n waits for the anniversary, so a tier of years comes with
    /// its chip and not a day before it.
    public static func dailyMarks(_ stretches: [Stretch], calendar: Calendar = .current) -> [(date: Date, days: Int)] {
        stretches.flatMap { s -> [(date: Date, days: Int)] in
            guard s.days >= 1 else { return [] }
            var year = 1, anniversary = date(of: 365, since: s.from, calendar: calendar)
            return (1...s.days).map { n -> (date: Date, days: Int) in
                let at = s.from + n * day
                while anniversary <= at {
                    year += 1
                    anniversary = date(of: year * 365, since: s.from, calendar: calendar)
                }
                return (date: Date(timeIntervalSince1970: TimeInterval(at)), days: min(n, year * 365 - 1))
            }
        }
    }
}
